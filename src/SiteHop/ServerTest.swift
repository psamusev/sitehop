import Foundation

let serversAtOnceKey = "ServersTestedAtOnce"
let serversAtOnceChoices = 1...5

/// How many servers a test may start at once, chosen in Settings → Advanced. Each takes one more VPN connection, so the
/// default is low; a plan that allows fewer gets fewer (`TestsAtOnce`).
var serversTestedAtOnce: Int {
    let stored = UserDefaults.standard.integer(forKey: serversAtOnceKey)
    return serversAtOnceChoices.contains(stored) ? stored : 2
}

/// Tests of servers. Each runs in a temporary container of its own, next to the profile's tunnel, which stays as it is
/// unless the VPN plan allows only one connection.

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

/// How one server test ended, before anything is recorded.
private struct TestOutcome: Sendable {
    /// What the sites answered; nil when the tunnel didn't start.
    var report: DomainReport?
    var failure: SetupError?
    /// Nil when the test failed for a reason that has nothing to do with the server, such as Docker. Such a test ends the
    /// run and records nothing.
    var connection: TestConnection?
    /// The profile's own tunnel stopped answering while this test was connected.
    var silencedTunnel = false
    /// Among several tests at once: this one connected, but its tunnel no longer reached the internet at the end.
    var silent = false
    /// Among several tests at once: how many were seen working together, this one included.
    var together = 1
}

/// The tests that run at once, next to the profile's tunnel. Tells whether they disturb each other or the tunnel.
private final class TestCrowd: @unchecked Sendable {
    /// The profile's own tunnel, if it worked when the tests started.
    let tunnelPort: Int?
    /// How many tests at once are known to work.
    private let known: Int
    private let lock = NSLock()
    private var ports: Set<Int> = []
    private var finished: [(test: Int, outcome: TestOutcome)] = []
    private let ready = DispatchSemaphore(value: 0)

    init(tunnelPort: Int?, known: Int) {
        self.tunnelPort = tunnelPort
        self.known = known
    }

    func connected(_ port: Int) { lock.withLock { _ = ports.insert(port) } }
    func disconnected(_ port: Int) { lock.withLock { _ = ports.remove(port) } }

    func finish(_ test: Int, _ outcome: TestOutcome) {
        lock.withLock { finished.append((test, outcome)) }
        ready.signal()
    }

    /// Waits for the next test to end.
    func next() -> (test: Int, outcome: TestOutcome) {
        ready.wait()
        return lock.withLock { finished.removeFirst() }
    }

    /// Looks at the connections while the test on `port` still holds its own. Blocking.
    func judge(_ outcome: inout TestOutcome, port: Int, allLoaded: Bool) {
        // A test whose every site has just loaded worked, whatever this one address answers.
        let answers = allLoaded || tunnelAnswers(port: port)
        outcome.silent = !answers
        outcome.silencedTunnel = tunnelPort.map { !tunnelAnswers(port: $0) } == true
        let connected = lock.withLock { ports }
        guard answers, !outcome.silencedTunnel, connected.count > known else { return }
        if connected.allSatisfy({ tunnelAnswers(port: $0) }) { outcome.together = connected.count }
    }
}

/// Starts a test container on one server and returns the port of its proxy.
private func startTestTunnel(_ slot: TestSlot, address: String, cancelled: @escaping () -> Bool, progress: ((String) -> Void)?,
                             loginRefused: inout Bool) throws -> Int {
    let profile = slot.profile
    try requireUsableTunnelSetup(profile)
    var (compose, environment) = try composeArguments(profile: profile, project: slot.project)
    try waitForDockerEngine(openApp: false, cancelled: cancelled)
    try ensureTunnelImage(compose: compose, environment: environment, progress: progress, cancelled: cancelled)
    guard let server = Pool.load(profile).servers.first(where: { $0.address == address }) else {
        throw SetupError("The server \(address) is no longer in the list.")
    }
    let config = renderRuntimeConfig(try storedConfig(profile), server: server)
    try slot.writeConfig(config)
    let port = try freeLoopbackPort()
    environment["SITEHOP_PORT"] = String(port)
    environment["SITEHOP_CONFIG_NAME"] = slot.configName
    environment["SITEHOP_CONFIG_FINGERPRINT"] = configFingerprint(config)
    do {
        try composeUp(compose, environment, port: port, cancelled: cancelled)
    } catch let error as SetupError where error.code == .unhealthy {
        loginRefused = loginWasRefused(compose, environment)
        throw error
    }
    return port
}

/// Checks the domains through one server, in a temporary container. Records nothing. Blocking.
/// With `watchedPort`, it also sees whether the tunnel on that port still answers while the test is connected; with
/// `crowd`, whether the tests that run at once get along.
private func tryServer(profile: String, address: String, domains: [String], watchedPort: Int? = nil, crowd: TestCrowd? = nil,
                       cancelled: @escaping () -> Bool,
                       downloadProgress: ((String) -> Void)?) -> TestOutcome {
    var loginRefused = false
    do {
        let slot = try TestSlot.takeFree(profile)
        defer {
            do { try slot.cleanUp() } catch {
                FileHandle.standardError.write(Data("The test container \(slot.project) was not removed: \(error.localizedDescription)\n".utf8))
            }
        }
        let port = try startTestTunnel(slot, address: address, cancelled: cancelled, progress: downloadProgress,
                                       loginRefused: &loginRefused)
        crowd?.connected(port)
        // Before the container goes, so no other test takes its end for a lost connection.
        defer { crowd?.disconnected(port) }
        let report = checkDomainsBlocking(domains, port: port, cancelled: cancelled)
        if report?.failed.isEmpty == false, !cancelled() { try requireRunningEngine() }
        if let crowd {
            var outcome = TestOutcome(report: report, connection: .connected)
            if let report, !cancelled() { crowd.judge(&outcome, port: port, allLoaded: !domains.isEmpty && report.failed.isEmpty) }
            return outcome
        }
        let silenced = !cancelled() && watchedPort.map { !tunnelAnswers(port: $0) } == true
        return TestOutcome(report: report, connection: .connected, silencedTunnel: silenced)
    } catch {
        let failure = error as? SetupError ?? SetupError(error.localizedDescription)
        return TestOutcome(failure: failure, connection: failure.code == .unhealthy ? (loginRefused ? .loginRefused : .failed) : nil)
    }
}

/// Stores how a test of the domains ended and returns the server's new state.
private func recordTest(profile: String, address: String, domains: [String], _ outcome: TestOutcome) -> PoolServer? {
    var result: PoolServer?
    try? Pool.update(profile) { pool in
        guard let index = pool.servers.firstIndex(where: { $0.address == address }) else { return }
        if let report = outcome.report {
            pool.record(at: index, domains: domains, failed: report.failed, refused: report.refused)
            result = pool.servers[index]
        } else {
            result = pool.servers[index]
            result?.checkedAt = Date()
            result?.error = outcome.failure?.message
            pool.recordNoConnection(address, outcome.failure?.message)
        }
    }
    return result
}

/// Whether the profile's own tunnel has a running container, started by this or another SiteHop process.
private func tunnelRuns(_ profile: String) -> Bool {
    let list = try? dockerCommand(["ps", "--quiet", "--filter", "label=com.docker.compose.project=\(composeProject(profile))"], timeout: 10)
    return list?.status == 0 && list?.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
}

/// Whether the tunnel on this port reaches the internet now. Asks its proxy for a connection and closes it again: the
/// container's own health check can take a minute to notice a lost VPN connection. Blocking, up to 5 seconds.
func tunnelAnswers(port: Int) -> Bool {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return false }
    defer { close(descriptor) }
    var timeout = timeval(tv_sec: 5, tv_usec: 0)
    setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var on: Int32 = 1
    setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    address.sin_port = UInt16(port).bigEndian
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
    }
    let request = "CONNECT api.ipify.org:443 HTTP/1.1\r\nHost: api.ipify.org:443\r\n\r\n"
    guard connected, send(descriptor, request, request.utf8.count, 0) == request.utf8.count else { return false }
    var reply = [UInt8](repeating: 0, count: 64)
    let count = recv(descriptor, &reply, reply.count, 0)
    return count > 0 && String(decoding: reply.prefix(count), as: UTF8.self).split(separator: " ").dropFirst().first?.hasPrefix("200") == true
}

/// Why the profile's own tunnel is stopped during a server test.
enum TestPause {
    /// To see whether a server that failed connects on its own.
    case checking
    /// The VPN plan seems to allow one connection.
    case oneConnection

    var text: String {
        switch self {
        case .checking: return "The VPN is paused for a moment to test a server on its own."
        case .oneConnection: return "Your VPN plan seems to allow one connection, so the VPN is paused during tests."
        }
    }
}

/// Tests servers in order, up to `atOnce` together, and returns the first that loads every domain. Blocking.
/// `problem` says why the run ended early, such as a Docker engine that stopped. It is no server's fault, so the test that
/// ran into it records nothing.
///
/// Servers are tested one at a time until one has connected, which shows that the plan allows a connection next to the
/// tunnel. A server that fails among others, in a way that a further connection limit may have caused, is tested again on
/// its own before it is blamed; if it then connects, fewer are tested at once (`TestsAtOnce`).
///
/// The profile's own tunnel stays in use, unless its plan turns out to allow one connection (`ConnectionLimitWatch`). Then
/// it is stopped for the rest of the tests, and the caller starts it again; `pausing` hears of that, and gets nil once the
/// tunnel is back before the tests end. A failure that the limit may have caused is recorded only once that is ruled out.
///
/// Domains whose stored result is reused (`reusing`) aren't checked, and a server that needs no check isn't started at all.
/// `cancelled` lets the caller abandon the run, also in the middle of a test, which then records nothing. `progress` sees
/// each server before and after its test; a server that is tested again, or whose failure was unclear, comes later.
func runServerTests(profile: String, addresses: [String], domains: [String], stopAtFirstPass: Bool,
                    reusing: ReusedResults = .none, atOnce wanted: Int = serversTestedAtOnce,
                    cancelled: @escaping @Sendable () -> Bool = { false }, downloadProgress: (@Sendable (String) -> Void)? = nil,
                    pausing: (TestPause?) -> Void = { _ in },
                    progress: (_ index: Int, _ address: String, _ result: PoolServer?) -> Void) -> (passed: PoolServer?, problem: SetupError?) {
    typealias Test = (index: Int, address: String, sites: [String])
    let start = Pool.load(profile)
    let port = Settings.load(profile).port
    var watch = ConnectionLimitWatch(extraConnectionWorks: start.extraConnection?.works == true)
    var limited = start.testsNeedPause()
    var pause: TestPause?
    /// Failures that the connection limit may have caused.
    var unclear: [(test: Test, outcome: TestOutcome)] = []
    var passed: PoolServer?
    var problem: SetupError?
    var done: Bool { cancelled() || problem != nil || stopAtFirstPass && passed != nil }
    var crowdLimits = start.testsAtOnce ?? TestsAtOnce()
    var waiting = Array(addresses.enumerated())[...]

    func report(_ test: Test, _ result: PoolServer?) {
        progress(test.index, test.address, result)
        if let result, result.reachable(for: domains) == true { passed = passed ?? result }
    }
    func record(_ test: Test, _ outcome: TestOutcome) {
        guard outcome.connection != nil else { problem = problem ?? outcome.failure; return }
        report(test, recordTest(profile: profile, address: test.address, domains: test.sites, outcome))
    }
    func rememberCrowdLimits() {
        let limits = crowdLimits
        try? Pool.update(profile) { $0.testsAtOnce = limits }
    }
    func run(_ test: Test, watchedPort: Int? = nil) -> TestOutcome {
        tryServer(profile: profile, address: test.address, domains: test.sites, watchedPort: watchedPort, cancelled: cancelled,
                  downloadProgress: downloadProgress)
    }
    /// Holds the tunnel's lock, so no other SiteHop process starts the tunnel meanwhile.
    func runAlone(_ test: Test, _ reason: TestPause) -> TestOutcome {
        TunnelLock.hold(profile) {
            if pause != reason { pause = reason; pausing(reason) }
            if tunnelRuns(profile) {
                do { try stopGluetunLocked(profile: profile) } catch {
                    return TestOutcome(failure: error as? SetupError ?? SetupError(error.localizedDescription))
                }
            }
            return run(test)
        }
    }
    func recordUnclear() {
        for (test, outcome) in unclear { record(test, outcome) }
        unclear = []
    }
    /// Pauses the tunnel from now on, and tests again what the limit has spoiled.
    func limit() {
        limited = true
        crowdLimits = TestsAtOnce()
        try? Pool.update(profile) {
            $0.extraConnection = ExtraConnection(works: false)
            $0.testsAtOnce = nil
        }
        for (test, _) in unclear {
            if done { break }
            progress(test.index, test.address, nil)
            let outcome = runAlone(test, .oneConnection)
            if cancelled() { break }
            record(test, outcome)
        }
        unclear = []
    }

    /// The next server that needs a test; reports those whose stored result does on the way.
    func next() -> Test? {
        while !done, let (index, address) = waiting.popFirst() {
            // One that has left the list since the run began needs no test.
            guard let stored = Pool.load(profile).servers.first(where: { $0.address == address }) else { continue }
            let test: Test = (index, address, sitesToTest(domains, on: stored, reusing: reusing))
            guard reusing != .none, !needsServerTest(domains, on: stored, reusing: reusing) else { return test }
            progress(index, address, nil)
            report(test, stored)
        }
        return nil
    }
    /// Some providers drop the older connection for a test. Then the tunnel comes back once the test is gone; one that
    /// stays silent has a problem of its own.
    func tunnelComesBack() -> Bool {
        let deadline = Date().addingTimeInterval(60)
        while !cancelled(), Date() < deadline {
            Thread.sleep(forTimeInterval: 1)
            if tunnelAnswers(port: port) { return true }
        }
        return false
    }

    /// Tests one server with no other test next to it. Returns whether it connected.
    func testAlone(_ test: Test, last: Bool) -> Bool {
        progress(test.index, test.address, nil)
        if limited, pause != nil || tunnelRuns(profile) {
            let outcome = runAlone(test, .oneConnection)
            if !cancelled() { record(test, outcome) }
            return outcome.connection == .connected
        }

        // Once a test has connected next to the tunnel, the tunnel needs no more watching.
        let answered = !watch.extraConnectionWorks && tunnelRuns(profile) && tunnelAnswers(port: port)
        let outcome = run(test, watchedPort: answered ? port : nil)
        if cancelled() { return false }
        guard let connection = outcome.connection else { record(test, outcome); return false }
        if connection == .connected {
            if outcome.silencedTunnel {
                let back = tunnelComesBack()
                if cancelled() { return false }
                if back { unclear.append((test, outcome)); limit() } else { record(test, outcome) }
                return true
            }
            if answered {
                _ = watch.suspects(.connected, last: false)
                try? Pool.update(profile) { $0.extraConnection = ExtraConnection(works: true) }
                recordUnclear()
            }
            record(test, outcome)
            return true
        }
        // Without a tunnel next to it, the failure is the server's own.
        guard !watch.extraConnectionWorks || connection == .loginRefused, tunnelRuns(profile) else { record(test, outcome); return false }
        unclear.append((test, outcome))
        guard watch.suspects(connection, last: last) else {
            if watch.extraConnectionWorks { recordUnclear() }
            return false
        }
        let again = connection == .loginRefused ? unclear.count - 1 : 0
        let retried = unclear[again].test
        progress(retried.index, retried.address, nil)
        let alone = runAlone(retried, .checking)
        if cancelled() { return false }
        unclear.remove(at: again)
        record(retried, alone)
        if problem != nil { return false }
        if alone.connection == .connected { limit(); return true }
        watch.pauseDidNotHelp()
        if watch.extraConnectionWorks { recordUnclear() }
        if (try? startGluetun(profile: profile, address: start.current, progress: downloadProgress)) != nil {
            pause = nil
            pausing(nil)
        }
        return false
    }

    /// Tests servers at once, starting the next as soon as one ends, and returns whether any connected. When a
    /// result may be the plan's fault, no more are started, and the servers in question are tested again on their own.
    func testTogether(_ first: [Test], width: Int) -> Bool {
        let crowd = TestCrowd(tunnelPort: tunnelRuns(profile) && tunnelAnswers(port: port) ? port : nil, known: crowdLimits.works)
        // The tests run on other threads; everything else, such as storing results, stays on this one.
        let enough = TestCancellation()
        var tests: [Test] = []
        var running = 0, most = 0
        var suspects: [Test] = []
        var silenced = false, connected = false
        func start(_ test: Test) {
            let number = tests.count
            tests.append(test)
            running += 1
            most = max(most, running)
            progress(test.index, test.address, nil)
            DispatchQueue.global(qos: .userInitiated).async {
                crowd.finish(number, tryServer(profile: profile, address: test.address, domains: test.sites, crowd: crowd,
                                               cancelled: { cancelled() || enough.isCancelled }, downloadProgress: downloadProgress))
            }
        }
        func startMore() {
            while running < width, suspects.isEmpty, !silenced, let test = next() { start(test) }
            // Once a server has passed a switch's test, the others are stopped.
            if done { enough.cancel() }
        }
        first.forEach(start)
        startMore()
        while running > 0 {
            let (number, outcome) = crowd.next()
            running -= 1
            if cancelled() { continue }
            let test = tests[number]
            // Of the tests stopped because another server passed, one that had just finished still counts.
            if done, outcome.report == nil { continue }
            if outcome.together > crowdLimits.works { crowdLimits.connected(outcome.together); rememberCrowdLimits() }
            if outcome.silencedTunnel { silenced = true }
            if outcome.connection == .connected, !outcome.silent { connected = true }
            if let connection = outcome.connection, crowdLimits.needsTestAlone(connection, silent: outcome.silent, count: most) {
                suspects.append(test)
            } else {
                record(test, outcome)
            }
            startMore()
        }
        var tooMany = silenced && !done && tunnelComesBack()
        for test in suspects where !done {
            guard testAlone(test, last: waiting.isEmpty) else { continue }
            connected = true
            if !limited { tooMany = true }
        }
        if tooMany, !limited, !cancelled() { crowdLimits.failed(at: most); rememberCrowdLimits() }
        return connected
    }

    // Whether the plan lets the last test connect; without that, more at once would only fail together.
    var connects = watch.extraConnectionWorks
    while let test = next() {
        let width = crowdLimits.allowed(wanted)
        if width > 1, connects, !limited, pause == nil, let second = next() {
            // Failures among a number that has worked are the servers' own, so they are no reason to slow down.
            connects = testTogether([test, second], width: width) || crowdLimits.works > 1
        } else if !done {
            connects = testAlone(test, last: waiting.isEmpty)
        }
    }
    if !done { recordUnclear() }
    return (passed, problem)
}
