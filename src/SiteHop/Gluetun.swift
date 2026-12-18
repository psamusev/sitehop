import Foundation
import CryptoKit

let gluetunService = "gluetun"

func composeFile() throws -> URL {
    if let path = ProcessInfo.processInfo.environment["SITEHOP_COMPOSE_FILE"], !path.isEmpty {
        return URL(fileURLWithPath: path)
    }
    if let url = Bundle.main.url(forResource: "compose", withExtension: "yaml", subdirectory: "gluetun") { return url }
    throw SetupError("The app is missing its Gluetun configuration. Rebuild it with build.sh.")
}

/// The Compose project of a profile's tunnel: lowercase letters, digits and dashes, unique per profile name.
func composeProject(_ profile: String) -> String {
    let slug = String(profile.lowercased().unicodeScalars.map {
        CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789").contains($0) ? Character($0) : "-"
    }).split(separator: "-").joined(separator: "-").prefix(30)
    let hash = SHA256.hash(data: Data(profile.utf8)).prefix(3).map { String(format: "%02x", $0) }.joined()
    return "sitehop-" + (slug.isEmpty ? "" : slug + "-") + hash
}

func composeArguments(profile: String) throws -> (arguments: [String], environment: [String: String]) {
    guard ProfileStore.names().contains(profile) else { throw SetupError("The VPN profile “\(profile)” is missing.") }
    return (["compose", "-p", composeProject(profile), "-f", try composeFile().path],
            ["SITEHOP_PROFILE_DIR": ProfileStore.configDirectory(for: profile).path,
             "SITEHOP_SECRETS_DIR": ProfileStore.directory(for: profile).path,
             "SITEHOP_PORT": String(Settings.load(profile).port)])
}

/// Serializes changes to one profile's tunnel across SiteHop processes: the window and command-line runs share
/// its container. Re-entrant within a process; other processes wait on an flock of a file in the profile's folder.
enum TunnelLock {
    private final class Entry {
        let lock = NSRecursiveLock()
        var depth = 0
        var descriptor: Int32 = -1
    }
    private static let guardLock = NSLock()
    /// Read and changed only while holding guardLock.
    nonisolated(unsafe) private static var entries: [String: Entry] = [:]

    static func hold<T>(_ profile: String, _ body: () throws -> T) rethrows -> T {
        guardLock.lock()
        let entry = entries[profile] ?? Entry()
        entries[profile] = entry
        guardLock.unlock()

        entry.lock.lock()
        defer { entry.lock.unlock() }
        if entry.depth == 0 {
            let folder = ProfileStore.directory(for: profile)
            if FileManager.default.fileExists(atPath: folder.path) {
                entry.descriptor = open(folder.appendingPathComponent(".tunnel.lock").path, O_CREAT | O_RDWR, 0o600)
                if entry.descriptor >= 0 { flock(entry.descriptor, LOCK_EX) }
            }
        }
        entry.depth += 1
        defer {
            entry.depth -= 1
            if entry.depth == 0, entry.descriptor >= 0 {
                flock(entry.descriptor, LOCK_UN)
                close(entry.descriptor)
                entry.descriptor = -1
            }
        }
        return try body()
    }
}

/// `progress` hears about slow steps, such as the first download of the tunnel image, from the calling thread.
/// The outcome goes to the event log unless `logged` is false, as in a server test, which starts one server after another.
func startGluetun(profile: String, address: String? = nil, openEngineApp: Bool = false, logged: Bool = true,
                  progress: ((String) -> Void)? = nil) throws {
    do {
        try TunnelLock.hold(profile) {
            try startGluetunLocked(profile: profile, address: address, openEngineApp: openEngineApp, progress: progress)
        }
    } catch {
        if logged { EventLog.record(.connectFailed, profile: profile, server: Pool.load(profile).currentNumber, code: EventCode(error)) }
        throw error
    }
    if logged { EventLog.record(.connected, profile: profile, server: Pool.load(profile).currentNumber) }
}

func startGluetunLocked(profile: String, address: String?, openEngineApp: Bool, progress: ((String) -> Void)?) throws {
    // A settings file from a newer SiteHop, or one that can't be read, has no port or domains we can trust.
    if let blocker = Settings.blocker(profile) { throw SetupError(blocker, .storedFile) }
    if let problem = dockerProblem(reuse: true) {
        throw SetupError(problem, problem == composeMissingMessage ? .composeMissing : problem == composeOutdatedMessage ? .composeOutdated : .dockerMissing)
    }
    var (compose, environment) = try composeArguments(profile: profile)
    try waitForDockerEngine(openApp: openEngineApp)
    try ensureTunnelImage(compose: compose, environment: environment, progress: progress)
    let port = Settings.load(profile).port

    // A running container is kept only when its label shows it started with this exact config.
    environment["SITEHOP_CONFIG_FINGERPRINT"] = try writeRuntimeConfig(profile: profile, address: address).fingerprint
    let up = try dockerCommand(compose + ["up", "-d", "--wait", "--wait-timeout", "60", gluetunService],
                               timeout: 90, environment: environment)
    guard up.status == 0 else {
        if up.output.contains("port is already allocated") || up.output.contains("address already in use") {
            throw SetupError("Another program or container already uses port \(port).", .portInUse)
        }
        if up.output.contains("is not a docker command") || up.output.contains("unknown command") {
            throw SetupError(composeMissingMessage, .composeMissing)
        }
        let detail = up.output.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
        throw SetupError("Gluetun did not become healthy. \(detail)", .unhealthy)
    }
    let published = try dockerCommand(compose + ["port", gluetunService, "8888"], timeout: 8, environment: environment)
    guard published.status == 0, published.output.trimmingCharacters(in: .whitespacesAndNewlines) == "127.0.0.1:\(port)" else {
        throw SetupError("Gluetun’s local proxy is unavailable at 127.0.0.1:\(port).", .proxyUnavailable)
    }
}

/// The image the Compose file runs, read from its `image:` line.
func tunnelImageName() throws -> String {
    let text = try String(contentsOf: composeFile(), encoding: .utf8)
    for line in text.split(whereSeparator: \.isNewline) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("image:") {
            let name = trimmed.dropFirst("image:".count).trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { return name }
        }
    }
    throw SetupError("The app’s Gluetun configuration names no image. Rebuild it with build.sh.")
}

private let registryRefused = "The registry refused the download of the tunnel software"

/// Why a `docker compose pull` failed, in words for the user, with a pointer to the Troubleshooting page.
func describePullFailure(_ output: String) -> String {
    // Image digests and layer IDs are hex and can contain "403" or "429"; they say nothing about the failure.
    let text = output.lowercased()
        .replacingOccurrences(of: #"sha256:[0-9a-f]+"#, with: " ", options: .regularExpression)
        .replacingOccurrences(of: #"[0-9a-f]{12,}"#, with: " ", options: .regularExpression)
    let offline = ["no such host", "dial tcp", "i/o timeout", "network is unreachable", "temporary failure in name resolution",
                   "could not resolve", "no route to host", "connection refused", "connection reset", "tls handshake timeout",
                   "context deadline exceeded", "server misbehaving", "unexpected eof"]
    let refused = ["denied", "unauthorized", "toomanyrequests", "too many requests", "rate limit", "forbidden"]
    let refusedStatus = #"(status|code|error|http)[ :=]*(403|429)\b|\b(403 forbidden|429 too many)"#
    let advice = "See “The tunnel software doesn’t download” in Troubleshooting."
    if offline.contains(where: text.contains) {
        return "The tunnel software couldn’t be downloaded: no internet connection, or the registry can’t be reached. \(advice)"
    }
    if refused.contains(where: text.contains) || text.range(of: refusedStatus, options: .regularExpression) != nil {
        return "\(registryRefused) (Docker Hub limits or denies some requests). \(advice)"
    }
    let detail = output.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
    return "The tunnel software couldn’t be downloaded. \(detail) \(advice)"
}

/// Downloads the Gluetun image as its own step, with a longer limit than `up`, when the engine doesn't have it yet.
func ensureTunnelImage(compose: [String], environment: [String: String], progress: ((String) -> Void)?) throws {
    let image = try tunnelImageName()
    if try dockerCommand(["image", "inspect", "--format", "{{.Id}}", image], timeout: 15).status == 0 { return }
    progress?("Downloading the tunnel software (first start only)…")
    let pull = try dockerCommand(compose + ["pull", gluetunService], timeout: 600, environment: environment,
                                 timeoutMessage: "The download of the tunnel software didn’t finish in 10 minutes. "
                                     + "See “The tunnel software doesn’t download” in Troubleshooting.")
    guard pull.status == 0 else {
        let message = describePullFailure(pull.output)
        throw SetupError(message, message.hasPrefix(registryRefused) ? .downloadRefused : .downloadFailed)
    }
}

/// The leftover tunnel projects to remove: those the engine lists as `sitehop-…` that no profile with domains owns.
func leftoverTunnelProjects(listed: [String], keep: Set<String>) -> [String] {
    Array(Set(listed.filter { $0.hasPrefix("sitehop-") && !keep.contains($0) })).sorted()
}

/// The Compose projects of the profiles that must keep their tunnel: those with domains, and those whose settings
/// can't be read, so nobody knows.
func neededTunnelProjects() -> Set<String> {
    Set(ProfileStore.names().filter(Settings.keepsTunnel).map(composeProject))
}

/// Removes one tunnel project, whether or not an imported profile still exists for it. Compose finds the project's
/// containers and network by their labels, so this works for projects an earlier session or a deleted profile left.
func removeTunnelProject(_ project: String) throws {
    let result = try dockerCommand(["compose", "-p", project, "down", "--timeout", "10"], timeout: 45)
    guard result.status == 0 else {
        throw SetupError("The tunnel \(project) did not stop. \(result.output.split(whereSeparator: \.isNewline).last ?? "")")
    }
}

/// Removes tunnels that nothing owns any more (after a crash, a force quit or a deleted profile), when the engine is
/// already running; never starts the engine. Returns the projects removed. Failures go to standard error. Blocking.
/// A project of an existing profile is removed under that profile's lock and only if the profile still has no domains
/// when it gets the lock, so a tunnel started meanwhile stays.
@discardableResult
func cleanUpLeftoverTunnels() -> [String] {
    guard dockerEngineAnswers(),
          let listing = try? dockerCommand(["compose", "ls", "--all", "--filter", "name=sitehop-", "--format", "json"], timeout: 20),
          listing.status == 0,
          let data = listing.output.data(using: .utf8),
          let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
    let owners = Dictionary(ProfileStore.names().map { (composeProject($0), $0) }, uniquingKeysWith: { first, _ in first })
    var removed: [String] = []
    for project in leftoverTunnelProjects(listed: rows.compactMap { $0["Name"] as? String }, keep: []) {
        do {
            if let profile = owners[project] {
                let done = try TunnelLock.hold(profile) { () -> Bool in
                    if Settings.keepsTunnel(profile) { return false }
                    try removeTunnelProject(project)
                    return true
                }
                if done { removed.append(project) }
            } else {
                try removeTunnelProject(project)
                removed.append(project)
            }
        } catch {
            FileHandle.standardError.write(Data("Leftover tunnel \(project) was not removed: \(error.localizedDescription)\n".utf8))
        }
    }
    return removed
}

func stopGluetun(profile: String) throws {
    try TunnelLock.hold(profile) { try stopGluetunLocked(profile: profile) }
}

func stopGluetunLocked(profile: String) throws {
    let (compose, environment) = try composeArguments(profile: profile)
    // Removes the container and the project's network, so nothing is left behind; the image stays for a quick start.
    let result = try dockerCommand(compose + ["down", "--timeout", "10"], timeout: 45, environment: environment)
    guard result.status == 0 else {
        throw SetupError("Gluetun did not stop. \(result.output.split(whereSeparator: \.isNewline).last ?? "")")
    }
}

/// Starts the tunnel on one server, checks the domains through it, and records the result. Blocking.
/// Domains whose stored result is reused (`reusing`) aren't checked, and a server that needs no check isn't started at all;
/// its stored result is returned. The result of a test that checked
/// only some domains still describes the whole list through the per-domain results.
@discardableResult
func testServer(profile: String, address: String, domains: [String], reusing: ReusedResults = .none,
                downloadProgress: ((String) -> Void)? = nil) -> PoolServer? {
    let stored = reusing == .none ? nil : Pool.load(profile).servers.first { $0.address == address }
    let toCheck = sitesToTest(domains, on: stored, reusing: reusing)
    if let stored, !needsServerTest(domains, on: stored, reusing: reusing) { return stored }
    var report = DomainReport(lines: [], summary: "", failed: [])
    var failure: String?
    // Held across start and check, so no other process moves the tunnel to another server mid-check.
    TunnelLock.hold(profile) {
        do {
            try startGluetun(profile: profile, address: address, logged: false, progress: downloadProgress)
            report = checkDomainsBlocking(toCheck, port: Settings.load(profile).port)
        } catch {
            failure = error.localizedDescription
        }
    }
    var result: PoolServer?
    try? Pool.update(profile) { pool in
        guard let index = pool.servers.firstIndex(where: { $0.address == address }) else { return }
        if let failure {
            pool.servers[index].checkedAt = Date()
            pool.servers[index].error = failure
        } else {
            pool.record(at: index, domains: toCheck, failed: report.failed, refused: report.refused)
        }
        result = pool.servers[index]
        // An unlisted server that can't even start the tunnel has most likely been retired.
        if failure != nil && !pool.servers[index].inDNS { pool.servers.remove(at: index) }
    }
    return result
}

/// Tests servers in order and returns the first that loads every domain. Blocking.
/// `shouldStop` lets the caller abandon the run; `progress` sees each server before and after its test.
func runServerTests(profile: String, addresses: [String], domains: [String], stopAtFirstPass: Bool,
                 reusing: ReusedResults = .none,
                 shouldStop: () -> Bool = { false }, downloadProgress: ((String) -> Void)? = nil,
                 progress: (_ index: Int, _ address: String, _ result: PoolServer?) -> Void) -> PoolServer? {
    var passed: PoolServer?
    for (index, address) in addresses.enumerated() {
        if shouldStop() { break }
        progress(index, address, nil)
        let result = testServer(profile: profile, address: address, domains: domains, reusing: reusing,
                                downloadProgress: downloadProgress)
        progress(index, address, result)
        if let result, result.reachable(for: domains) == true {
            passed = passed ?? result
            if stopAtFirstPass { break }
        }
    }
    return passed
}

/// Ticks exactly the servers that loaded every domain, when at least one did. Returns how many passed.
@discardableResult
func tickReachableServers(profile: String, domains: [String]) throws -> Int {
    var passed = 0
    try Pool.update(profile) { pool in
        passed = pool.servers.filter { $0.reachable(for: domains) == true }.count
        guard passed > 0 else { return }
        for index in pool.servers.indices {
            pool.servers[index].enabled = pool.servers[index].reachable(for: domains) == true
        }
    }
    return passed
}
