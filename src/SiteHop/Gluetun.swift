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
    private static var entries: [String: Entry] = [:]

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

func startGluetun(profile: String, address: String? = nil, openEngineApp: Bool = false) throws {
    try TunnelLock.hold(profile) { try startGluetunLocked(profile: profile, address: address, openEngineApp: openEngineApp) }
}

func startGluetunLocked(profile: String, address: String?, openEngineApp: Bool) throws {
    var (compose, environment) = try composeArguments(profile: profile)
    try waitForDockerEngine(openApp: openEngineApp)
    let port = Settings.load(profile).port

    // A running container is kept only when its label shows it started with this exact config.
    environment["SITEHOP_CONFIG_FINGERPRINT"] = try writeRuntimeConfig(profile: profile, address: address).fingerprint
    let up = try dockerCommand(compose + ["up", "-d", "--wait", "--wait-timeout", "60", gluetunService],
                               timeout: 90, environment: environment)
    guard up.status == 0 else {
        if up.output.contains("port is already allocated") || up.output.contains("address already in use") {
            throw SetupError("Another program or container already uses port \(port).")
        }
        if up.output.contains("is not a docker command") || up.output.contains("unknown command") {
            throw SetupError("The docker command has no Compose plugin. Install Docker Compose v2 for your engine.")
        }
        let detail = up.output.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
        throw SetupError("Gluetun did not become healthy. \(detail)")
    }
    let published = try dockerCommand(compose + ["port", gluetunService, "8888"], timeout: 8, environment: environment)
    guard published.status == 0, published.output.trimmingCharacters(in: .whitespacesAndNewlines) == "127.0.0.1:\(port)" else {
        throw SetupError("Gluetun’s local proxy is unavailable at 127.0.0.1:\(port).")
    }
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
@discardableResult
func testServer(profile: String, address: String, domains: [String]) -> PoolServer? {
    var failed: [String] = []
    var failure: String?
    // Held across start and check, so no other process moves the tunnel to another server mid-check.
    TunnelLock.hold(profile) {
        do {
            try startGluetun(profile: profile, address: address)
            failed = checkDomainsBlocking(domains, port: Settings.load(profile).port)
        } catch {
            failure = error.localizedDescription
        }
    }
    var result: PoolServer?
    try? Pool.update(profile) { pool in
        guard let index = pool.servers.firstIndex(where: { $0.address == address }) else { return }
        pool.servers[index].checkedAt = Date()
        pool.servers[index].checkedDomains = domains
        pool.servers[index].failedDomains = failed
        pool.servers[index].error = failure
        result = pool.servers[index]
        // An unlisted server that can't even start the tunnel has most likely been retired.
        if failure != nil && !pool.servers[index].inDNS { pool.servers.remove(at: index) }
    }
    return result
}

/// Tests servers in order and returns the first that loads every domain. Blocking.
/// `shouldStop` lets the caller abandon the run; `progress` sees each server before and after its test.
func runServerTests(profile: String, addresses: [String], domains: [String], stopAtFirstPass: Bool,
                 shouldStop: () -> Bool = { false },
                 progress: (_ index: Int, _ address: String, _ result: PoolServer?) -> Void) -> PoolServer? {
    var passed: PoolServer?
    for (index, address) in addresses.enumerated() {
        if shouldStop() { break }
        progress(index, address, nil)
        let result = testServer(profile: profile, address: address, domains: domains)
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
