import Foundation

// The decisions behind the window's checks, server switches and 10-minute watch, apart from the window so they can be tested.

/// The sites a check covers. A full check covers every site. Otherwise it covers the `unchecked` ones, and
/// everything when none are left, which is what Check Again needs. `unchecked` is read only when it is used.
func sitesToCheck(domains: [String], unchecked: @autoclosure () -> [String], full: Bool) -> [String] {
    guard !full else { return domains }
    let pending = unchecked()
    return pending.isEmpty ? domains : pending
}

/// The sites to check once the tunnel is ready. A tunnel that wasn't ready when the check was asked for, or that moved
/// to another server meanwhile, needs the whole list checked, unless the check was a full one anyway.
/// `serverChanged` is read only when it is used.
func sitesToCheckWhenReady(planned: [String], domains: [String], full: Bool, wasReady: Bool,
                           serverChanged: @autoclosure () -> Bool) -> [String] {
    !full && (!wasReady || serverChanged()) ? domains : planned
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
    case restart
    case nothing
}

/// A VPN that is busy checking or testing servers is left alone; a ready tunnel is checked, a failed one restarted.
func watchAction(state: Tunnel.State, checking: Bool, serverTesting: Bool) -> WatchAction {
    guard !checking, !serverTesting else { return .nothing }
    switch state {
    case .ready: return .check
    case .failed: return .restart
    default: return .nothing
    }
}

/// The servers a switch tries, best first: the ticked ones other than the current, at most `serversTriedPerSwitch`.
func switchCandidates(_ pool: ServerPool, domains: [String]) -> [PoolServer] {
    Array(Pool.alternatives(pool, domains: domains).prefix(serversTriedPerSwitch))
}
