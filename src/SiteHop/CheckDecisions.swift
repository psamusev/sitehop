import Foundation

// The decisions behind the window's checks, server switches and 10-minute watch, apart from the window so they can be tested.

/// What a site's answer at its home page says.
enum SiteAnswer: Equatable {
    /// The site was reached. Hosts that only serve files or an API often have nothing at `/`, so "not found" counts too.
    case reached
    /// The site answered but refused. It may block the VPN's address or just have nothing to show at `/`; one server
    /// alone can't tell, so servers are compared (`ServerPool.settleUnclearSites`).
    case refused
    case failed
}

func siteAnswer(status: Int) -> SiteAnswer {
    switch status {
    case 200..<400, 404, 405, 410: return .reached
    // "Unavailable for legal reasons": blocked in the server's country.
    case 451: return .failed
    case 400..<500: return .refused
    default: return .failed
    }
}

/// Which sites a check in the window covers.
enum CheckScope {
    /// Every site: Check Again, a tunnel start and the 10-minute watch.
    case everySite
    /// The sites with no result on the server in use: after a site was added.
    case newSites
    /// The sites with no recent pass on the server in use: after a switch or server test, which has just checked the others.
    case afterServerTest
}

/// The sites a check covers, given the server in use; none when every site has the result its scope asks for.
/// With no known server, every site. Zones are never checked. `server` is read only when it is used.
func sitesToCheck(_ scope: CheckScope, domains: [String], server: @autoclosure () -> PoolServer?) -> [String] {
    guard scope != .everySite, let server = server() else { return withoutZones(domains) }
    return scope == .newSites ? server.unchecked(in: domains) : server.withoutRecentPass(in: domains)
}

/// The sites to check once the tunnel is ready. A tunnel that wasn't ready when the check was asked for, or that moved
/// to another server meanwhile, needs the whole list checked. `serverChanged` is read only when it is used.
func sitesToCheckWhenReady(_ scope: CheckScope, planned: [String], domains: [String], wasReady: Bool,
                           serverChanged: @autoclosure () -> Bool) -> [String] {
    scope != .everySite && (!wasReady || serverChanged()) ? withoutZones(domains) : planned
}

/// Which stored results a server test uses instead of checking those sites again.
enum ReusedResults {
    case none
    /// Every recent result: Test All Servers.
    case recent
    /// Only recent passes: a switch that a new site caused. A site that failed here before gets another try,
    /// because the switch can't choose this server unless every site passes.
    case recentPasses
}

/// The sites a server test checks; none when stored results cover them all, or when the list has only zones.
func sitesToTest(_ domains: [String], on server: PoolServer?, reusing: ReusedResults) -> [String] {
    // A server whose tunnel didn't start has no trustworthy results: everything is checked again.
    guard let server, server.error == nil else { return withoutZones(domains) }
    switch reusing {
    case .none: return withoutZones(domains)
    case .recent: return server.unchecked(in: domains, recent: true)
    case .recentPasses: return server.withoutRecentPass(in: domains)
    }
}

/// Whether a server test has to start the tunnel on `server`: to check sites or, with only zones in the list, to see that
/// it connects, unless it has done so recently and that result may be used.
func needsServerTest(_ domains: [String], on server: PoolServer?, reusing: ReusedResults, now: Date = Date()) -> Bool {
    guard withoutZones(domains).isEmpty else { return !sitesToTest(domains, on: server, reusing: reusing).isEmpty }
    guard reusing != .none, let server, server.error == nil, let checkedAt = server.checkedAt else { return true }
    return now.timeIntervalSince(checkedAt) > recentResultLifetime
}

/// What a finished check does about its failed sites.
enum FailureOutcome: Equatable {
    /// Start a server switch.
    case switchServer
    /// The sites failed on every server tried, so the server stays; the warning names them.
    case failsOnEveryServer([String])
    /// Only the 10-minute watch: the failed sites don't answer over the normal route either, so they may be down.
    case mayBeDown
    case nothing
}

/// A `watch` check ignores failures that also happen over the normal route, because then the site is down rather than the
/// server. A failure starts a switch only if switching is allowed and the site hasn't already failed on every server tried.
func failureOutcome(failed: [String], downEverywhere: [String], failsOnEveryServer: Set<String>, watch: Bool,
                    allowSwitch: Bool) -> FailureOutcome {
    let notDown = watch ? failed.filter { !downEverywhere.contains($0) } : failed
    let serverFailures = notDown.filter { !failsOnEveryServer.contains($0) }
    if !serverFailures.isEmpty, allowSwitch { return .switchServer }
    if allowSwitch, !notDown.isEmpty, serverFailures.isEmpty { return .failsOnEveryServer(notDown) }
    if !failed.isEmpty, notDown.isEmpty { return .mayBeDown }
    return .nothing
}

/// What the 10-minute watch does for one VPN.
enum WatchAction: Equatable {
    case check
    /// The VPN has only zones, so there is no site to check: see that the tunnel still reaches the internet.
    case checkConnection
    case restart
    case nothing
}

/// A VPN that is busy checking or testing servers is left alone; a ready tunnel is checked, a failed one restarted.
func watchAction(state: Tunnel.State, checking: Bool, serverTesting: Bool, domains: [String]) -> WatchAction {
    guard !checking, !serverTesting else { return .nothing }
    switch state {
    case .ready: return withoutZones(domains).isEmpty ? .checkConnection : .check
    case .failed: return .restart
    default: return .nothing
    }
}

/// The server to use after a test of several: the one that passed; otherwise the one used before, if it is ticked and opens
/// every site as far as anyone can tell. Nil leaves the choice to `Pool.choose`.
/// With `stay`, as after a test of every server, one that does as well as any is kept, so the tunnel isn't interrupted.
func serverAfterTest(_ pool: ServerPool, passed: String?, before: String?, domains: [String], stay: Bool = false) -> String? {
    if let passed, !stay { return passed }
    return pool.servers.first { $0.address == before && $0.enabled && $0.reachable(for: domains) == true }?.address ?? passed
}

/// The server to try after the tunnel didn't start on the `failed` ones, best first; nil when enough have been tried. Those
/// that failed an earlier start come last, so a long list gets its turn while nothing connects.
func serverAfterFailedStart(_ pool: ServerPool, failed: [String], earlier: Set<String>, domains: [String]) -> PoolServer? {
    guard failed.count <= serversTriedPerSwitch else { return nil }
    let left = Pool.alternatives(pool, domains: domains).filter { !failed.contains($0.address) }
    return left.first { !earlier.contains($0.address) } ?? left.first
}

/// The servers a switch tries, best first: the ticked ones other than the current, at most `serversTriedPerSwitch`.
/// With `.recentPasses`, equally ranked servers that need fewer sites checked come first.
func switchCandidates(_ pool: ServerPool, domains: [String], reusing: ReusedResults = .none) -> [PoolServer] {
    var servers = Pool.alternatives(pool, domains: domains)
    if reusing == .recentPasses {
        let order = servers.enumerated().map { offset, server in
            (key: (Pool.rank(server, domains), sitesToTest(domains, on: server, reusing: reusing).count, offset), server: server)
        }
        servers = order.sorted { $0.key < $1.key }.map(\.server)
    }
    return Array(servers.prefix(serversTriedPerSwitch))
}

/// How a server test next to the running tunnel ended, as far as its VPN connection goes.
enum TestConnection {
    case connected
    /// The provider refused the login, which works for the tunnel.
    case loginRefused
    case failed
}

/// Decides when failed server tests may be the VPN plan's fault: a plan that allows one connection refuses every test next
/// to the running tunnel. The suspicion is then checked by pausing the tunnel and testing a server again on its own.
struct ConnectionLimitWatch {
    /// A test has connected next to the tunnel, so only a refused login is still suspicious.
    private(set) var extraConnectionWorks: Bool
    private var failures = 0
    /// Doubles after each pause that didn't help, so a list of dead servers doesn't interrupt the VPN again and again.
    private var failuresNeeded = 2
    private var pausedInVain = false

    init(extraConnectionWorks: Bool) { self.extraConnectionWorks = extraConnectionWorks }

    /// Whether to pause the tunnel now and test again. `last` says that no other server is left to try.
    mutating func suspects(_ connection: TestConnection, last: Bool) -> Bool {
        switch connection {
        case .connected:
            extraConnectionWorks = true
            return false
        case .loginRefused where !pausedInVain:
            return true
        case .loginRefused, .failed:
            guard !extraConnectionWorks else { return false }
            failures += 1
            return failures >= failuresNeeded || last && !pausedInVain
        }
    }

    /// The server didn't connect with the tunnel paused either.
    mutating func pauseDidNotHelp() {
        pausedInVain = true
        failuresNeeded *= 2
    }
}

/// How many servers a VPN's plan lets SiteHop test at once, as far as tests have shown.
struct TestsAtOnce: Codable, Equatable {
    /// The most tests that were connected together, all of them working.
    private(set) var works = 1
    /// Set when more than this failed together although a server connects on its own.
    private(set) var limit: Int?
    private(set) var limitAt: Date?

    /// How many to run when the user wants `wanted`. A limit is forgotten after `connectionLimitLifetime`.
    func allowed(_ wanted: Int, now: Date = Date()) -> Int {
        guard let limit, let limitAt, now.timeIntervalSince(limitAt) < connectionLimitLifetime else { return max(1, wanted) }
        return max(1, min(wanted, limit))
    }

    mutating func connected(_ count: Int) { works = max(works, count) }

    /// A server failed among `count` tests at once, but connects on its own.
    mutating func failed(at count: Int, now: Date = Date()) {
        guard count > 1 else { return }
        limit = count - 1
        limitAt = now
        works = min(works, count - 1)
    }

    /// Whether a result from `count` tests at once may be the plan's fault, so the server is tested again on its own
    /// before it is blamed. `silent` says that the test connected but no longer reached the internet at its end.
    func needsTestAlone(_ connection: TestConnection, silent: Bool, count: Int) -> Bool {
        switch connection {
        case .loginRefused: return true
        case .failed: return count > works
        case .connected: return silent
        }
    }
}
