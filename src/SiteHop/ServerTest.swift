import Foundation

/// Tests of servers. Each runs in a temporary container of its own, next to the profile's tunnel, which stays as it is.

/// Tells a server test that runs on another thread to stop.
final class TestCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
}

/// Ctrl-C and the like during `--test-servers`: noted here instead of ending the process, so the test can remove its container.
/// A handler, unlike an ignored signal, isn't passed on to the docker commands.
enum Interrupt {
    nonisolated(unsafe) private(set) static var requested: sig_atomic_t = 0
    private static let signals = [SIGINT, SIGTERM, SIGHUP]
    static func watch() { for number in signals { signal(number) { _ in Interrupt.requested = 1 } } }
    static func stopWatching() { for number in signals { signal(number, SIG_DFL) } }
}

/// One of a profile's places for a test container. It is held through an flock, which ends with the process even after a
/// crash, so a cleanup in any SiteHop process can tell a running test from what a crash left behind.
final class TestSlot {
    let profile: String
    let number: Int
    private let descriptor: Int32

    private init(profile: String, number: Int, descriptor: Int32) {
        self.profile = profile
        self.number = number
        self.descriptor = descriptor
    }

    deinit { close(descriptor) }

    /// Nil while another test holds it.
    static func take(_ profile: String, _ number: Int) -> TestSlot? {
        let file = ProfileStore.directory(for: profile).appendingPathComponent(".test-\(number).lock")
        let descriptor = open(file.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return nil }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { close(descriptor); return nil }
        return TestSlot(profile: profile, number: number, descriptor: descriptor)
    }

    static func takeFree(_ profile: String) throws -> TestSlot {
        for number in 1...20 {
            if let slot = take(profile, number) { return slot }
        }
        throw SetupError("A server test can’t start for “\(profile)”: its folder can’t be written, or too many tests run.")
    }

    var project: String { testProject(composeProject(profile), number) }
    /// Next to profile.conf, because it refers to the same certificate files.
    var configName: String { ".sitehop-test-\(number).conf" }
    private var configFile: URL { ProfileStore.configDirectory(for: profile).appendingPathComponent(configName) }

    func writeConfig(_ text: String) throws {
        removeConfig()
        try ProfileStore.writePrivate(Data(text.utf8), to: configFile)
    }

    func removeConfig() { try? FileManager.default.removeItem(at: configFile) }

    /// Removes the test's container and config.
    func cleanUp() throws {
        removeConfig()
        try removeTunnelProject(project)
    }
}

func testProject(_ project: String, _ number: Int) -> String { "\(project)-test-\(number)" }

/// The tunnel project and slot number of a test's project; nil for any other name.
func testProjectParts(_ name: String) -> (project: String, number: Int)? {
    guard let range = name.range(of: "-test-", options: .backwards), let number = Int(name[range.upperBound...]), number > 0,
          name == testProject(String(name[..<range.lowerBound]), number) else { return nil }
    return (String(name[..<range.lowerBound]), number)
}

/// A loopback port nothing uses right now, picked by macOS.
func freeLoopbackPort() throws -> Int {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    defer { if descriptor >= 0 { close(descriptor) } }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafeMutablePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            descriptor >= 0 && bind(descriptor, $0, length) == 0 && getsockname(descriptor, $0, &length) == 0
        }
    }
    guard bound else { throw SetupError("No free local port for a server test.") }
    return Int(UInt16(bigEndian: address.sin_port))
}

/// Starts a test container on one server and returns the port of its proxy.
private func startTestTunnel(_ slot: TestSlot, address: String, cancelled: @escaping () -> Bool,
                             progress: ((String) -> Void)?) throws -> Int {
    let profile = slot.profile
    try requireUsableTunnelSetup(profile)
    var (compose, environment) = try composeArguments(profile: profile, project: slot.project)
    try waitForDockerEngine(openApp: false)
    try ensureTunnelImage(compose: compose, environment: environment, progress: progress, cancelled: cancelled)
    guard let server = Pool.load(profile).servers.first(where: { $0.address == address }) else {
        throw SetupError("The server \(address) is no longer in the list.")
    }
    let source = try String(contentsOf: ProfileStore.configDirectory(for: profile).appendingPathComponent(sourceConfigName), encoding: .utf8)
    let config = renderRuntimeConfig(source, server: server)
    try slot.writeConfig(config)
    let port = try freeLoopbackPort()
    environment["SITEHOP_PORT"] = String(port)
    environment["SITEHOP_CONFIG_NAME"] = slot.configName
    environment["SITEHOP_CONFIG_FINGERPRINT"] = configFingerprint(config)
    try composeUp(compose, environment, port: port, cancelled: cancelled)
    return port
}

/// Checks the domains through one server, in a temporary container, and records the result. Blocking.
/// Domains whose stored result is reused (`reusing`) aren't checked, and a server that needs no check isn't started at all;
/// its stored result is returned. The result of a test that checked
/// only some domains still describes the whole list through the per-domain results.
/// Nil, with nothing recorded, when it was cancelled.
@discardableResult
func testServer(profile: String, address: String, domains: [String], reusing: ReusedResults = .none,
                cancelled: @escaping () -> Bool = { false }, downloadProgress: ((String) -> Void)? = nil) -> PoolServer? {
    let stored = reusing == .none ? nil : Pool.load(profile).servers.first { $0.address == address }
    let toCheck = sitesToTest(domains, on: stored, reusing: reusing)
    if let stored, !needsServerTest(domains, on: stored, reusing: reusing) { return stored }
    var report: DomainReport?
    var failure: String?
    do {
        let slot = try TestSlot.takeFree(profile)
        defer {
            do { try slot.cleanUp() } catch {
                FileHandle.standardError.write(Data("The test container \(slot.project) was not removed: \(error.localizedDescription)\n".utf8))
            }
        }
        let port = try startTestTunnel(slot, address: address, cancelled: cancelled, progress: downloadProgress)
        report = checkDomainsBlocking(toCheck, port: port, cancelled: cancelled)
    } catch {
        failure = error.localizedDescription
    }
    if cancelled() { return nil }
    var result: PoolServer?
    try? Pool.update(profile) { pool in
        guard let index = pool.servers.firstIndex(where: { $0.address == address }) else { return }
        if let report {
            pool.record(at: index, domains: toCheck, failed: report.failed, refused: report.refused)
        } else {
            pool.servers[index].checkedAt = Date()
            pool.servers[index].error = failure
        }
        result = pool.servers[index]
        // An unlisted server that can't even start the tunnel has most likely been retired.
        if failure != nil && !pool.servers[index].inDNS { pool.servers.remove(at: index) }
    }
    return result
}

/// Tests servers in order and returns the first that loads every domain. Blocking. Never touches the profile's own tunnel.
/// `cancelled` lets the caller abandon the run, also in the middle of a test; `progress` sees each server before and after its test.
func runServerTests(profile: String, addresses: [String], domains: [String], stopAtFirstPass: Bool,
                    reusing: ReusedResults = .none,
                    cancelled: @escaping () -> Bool = { false }, downloadProgress: ((String) -> Void)? = nil,
                    progress: (_ index: Int, _ address: String, _ result: PoolServer?) -> Void) -> PoolServer? {
    var passed: PoolServer?
    for (index, address) in addresses.enumerated() {
        if cancelled() { break }
        progress(index, address, nil)
        let result = testServer(profile: profile, address: address, domains: domains, reusing: reusing,
                                cancelled: cancelled, downloadProgress: downloadProgress)
        if cancelled() { break }
        progress(index, address, result)
        if let result, result.reachable(for: domains) == true {
            passed = passed ?? result
            if stopAtFirstPass { break }
        }
    }
    return passed
}
