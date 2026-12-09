import AppKit

/// What to do when asked to quit. A quit from the user asks about the browser; one from macOS (logout, restart or
/// shutdown) asks nothing, leaves the browser alone (it is quitting too) and stops the tunnels within a few seconds.
enum QuitPlan: String {
    case askAboutBrowser = "ask"
    case stopTunnels = "stop-tunnels"
    case stopTunnelsQuickly = "stop-tunnels-quickly"
}

func quitPlan(systemQuit: Bool, browserRunning: Bool) -> QuitPlan {
    if systemQuit { return .stopTunnelsQuickly }
    return browserRunning ? .askAboutBrowser : .stopTunnels
}

/// How long a system quit waits for the tunnels to stop before replying anyway.
let systemQuitTunnelTimeout: TimeInterval = 4

private func fourCharCode(_ text: String) -> UInt32 {
    text.utf8.reduce(0) { $0 << 8 | UInt32($1) }
}

/// The reasons loginwindow puts on the quit Apple event (`keyAEQuitReason`) for logout, restart and shutdown:
/// kAELogOut, kAEReallyLogOut, kAERestart, kAEShowRestartDialog, kAEShutDown and kAEShowShutdownDialog. Only
/// kAEReallyLogOut, kAERestart and kAEShutDown (plus kAEQuitAll) are documented as quit reasons; the others are
/// kept defensively.
private let systemQuitReasons: Set<UInt32> = Set(["logo", "rlgo", "rest", "rrst", "shut", "rsdn"].map(fourCharCode))

func isSystemQuitReason(_ text: String) -> Bool {
    systemQuitReasons.contains(fourCharCode(text))
}

/// True when the Apple event being handled is a quit request that carries a logout, restart or shutdown reason.
func currentAppleEventIsSystemQuit() -> Bool {
    guard let event = NSAppleEventManager.shared().currentAppleEvent,
          event.eventClass == fourCharCode("aevt"), event.eventID == fourCharCode("quit"),
          let reason = event.attributeDescriptor(forKeyword: fourCharCode("why?")) ?? event.paramDescriptor(forKeyword: fourCharCode("why?"))
    else { return false }
    return systemQuitReasons.contains(reason.enumCodeValue) || systemQuitReasons.contains(reason.typeCodeValue)
}
