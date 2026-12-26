import AppKit

let browserModeKey = "BrowserMode"
let browserKey = "Browser"
let blockSitesKey = "BlockSitesWithoutVPN"

/// Whether the listed sites refuse to load while their VPN or SiteHop is off. Off by default: they open over the
/// normal connection then. The browser gets the choice with its rules, so a change needs a relaunch.
var blocksSitesWithoutVPN: Bool { UserDefaults.standard.bool(forKey: blockSitesKey) }

/// How the launcher starts the browser with the proxy settings.
enum BrowserMode: String, CaseIterable {
    /// The user's usual browser profile. The launcher quits the browser and reopens it with its tabs.
    case usual
    /// A separate browser profile with its own data folder, running next to the usual one.
    case separate

    func title(_ browser: Browser) -> String {
        switch self {
        case .usual: return "Your usual \(browser.name) profile (quits and reopens it)"
        case .separate: return "Separate SiteHop profile (own logins)"
        }
    }

    static var saved: BrowserMode {
        UserDefaults.standard.string(forKey: browserModeKey).flatMap(BrowserMode.init(rawValue:)) ?? .usual
    }
}

/// A Chromium-based browser. They all accept `--proxy-pac-url`, `--user-data-dir` and `--restore-last-session`.
struct Browser: Equatable {
    let id: String
    let name: String

    static let known: [Browser] = [
        Browser(id: "com.google.Chrome", name: "Google Chrome"),
        Browser(id: "com.google.Chrome.beta", name: "Chrome Beta"),
        Browser(id: "com.google.Chrome.dev", name: "Chrome Dev"),
        Browser(id: "com.google.Chrome.canary", name: "Chrome Canary"),
        Browser(id: "org.chromium.Chromium", name: "Chromium"),
        Browser(id: "com.microsoft.edgemac", name: "Microsoft Edge"),
        Browser(id: "com.brave.Browser", name: "Brave"),
        Browser(id: "com.vivaldi.Vivaldi", name: "Vivaldi"),
        Browser(id: "com.operasoftware.Opera", name: "Opera"),
        Browser(id: "company.thebrowser.Browser", name: "Arc"),
        Browser(id: "ru.yandex.desktop.yandex-browser", name: "Yandex Browser"),
    ]

    /// Known browsers that are installed, in the order above.
    static func installed() -> [Browser] {
        known.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.id) != nil }
    }

    static var saved: Browser? {
        let all = installed()
        if let id = UserDefaults.standard.string(forKey: browserKey), let browser = all.first(where: { $0.id == id }) {
            return browser
        }
        return all.first
    }

    var url: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) }

    /// The separate profile SiteHop launches. It never touches the browser's usual profile.
    var dataDirectory: URL {
        ProfileStore.dataDirectory.appendingPathComponent("Browsers", isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
    }

    /// The separate instance, found through the "host-pid" target of the browser's SingletonLock in its data folder.
    func runningSeparate() -> NSRunningApplication? {
        let lock = dataDirectory.appendingPathComponent("SingletonLock").path
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: lock),
              let pid = Int32(target.split(separator: "-").last ?? ""),
              let app = NSRunningApplication(processIdentifier: pid),
              app.bundleIdentifier == id, !app.isTerminated else { return nil }
        return app
    }

    /// Instances other than the separate one, which use the usual profile.
    func runningUsual() -> [NSRunningApplication] {
        let separate = runningSeparate()?.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { !$0.isTerminated && $0.processIdentifier != separate }
    }

    /// Arguments for the browser, with the PAC rules that send the listed domains through their tunnels.
    /// The rules are in the argument itself, not behind an address: a browser that can't load its PAC again, after a
    /// network change for example, opens every site directly, and SiteHop may be gone by then.
    func arguments(mode: BrowserMode, pac: String) -> [String] {
        var arguments: [String]
        switch mode {
        case .usual:
            // The launcher quit the browser itself, so bring the user's tabs back.
            arguments = ["--restore-last-session"]
        case .separate:
            arguments = ["--user-data-dir=\(dataDirectory.path)", "--no-first-run", "--no-default-browser-check"]
        }
        return arguments + [rulesArgument + Data(pac.utf8).base64EncodedString()]
    }

    /// What a running instance of this browser got from SiteHop, also from an earlier session, going by the arguments it was
    /// started with. Nil when it has no rules of SiteHop, or belongs to another data folder.
    func launched(with arguments: [String]) -> LaunchedRules? {
        guard let rules = launchedRules(arguments) else { return nil }
        let folders = arguments.filter { $0.hasPrefix("--user-data-dir=") }
        if folders.isEmpty { return LaunchedRules(mode: .usual, routes: rules.routes, blocking: rules.blocking) }
        guard folders == ["--user-data-dir=\(dataDirectory.path)"] else { return nil }
        return LaunchedRules(mode: .separate, routes: rules.routes, blocking: rules.blocking)
    }

    /// A running browser that has SiteHop's rules, the one chosen in Settings first.
    static func runningWithRules() -> (browser: Browser, app: NSRunningApplication, rules: LaunchedRules)? {
        let chosen = UserDefaults.standard.string(forKey: browserKey)
        for browser in known.filter({ $0.id == chosen }) + known.filter({ $0.id != chosen }) {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: browser.id) where !app.isTerminated {
                guard let rules = browser.launched(with: processArguments(app.processIdentifier)) else { continue }
                // Nothing in the usual profile says which SiteHop opened it. One with a data folder of its own, as in the
                // tests, leaves it to the real one.
                if rules.mode == .separate || !ProfileStore.hasOwnDataDirectory { return (browser, app, rules) }
            }
            // The separate profile is only ever started by SiteHop, so without readable rules it has those of another version.
            if let app = browser.runningSeparate() { return (browser, app, LaunchedRules(mode: .separate, routes: nil, blocking: nil)) }
        }
        return nil
    }
}

/// The rules a browser was started with.
struct LaunchedRules: Equatable {
    let mode: BrowserMode
    /// Nil when another version of SiteHop wrote them in a form this one doesn't know.
    let routes: [Route]?
    let blocking: Bool?
}

private let rulesArgument = "--proxy-pac-url=data:application/x-ns-proxy-autoconfig;base64,"

/// The routes in a browser's arguments, and whether they block sites without a VPN. Nil when there is no script of SiteHop;
/// both parts are nil when it is one that this version wouldn't write.
private func launchedRules(_ arguments: [String]) -> (routes: [Route]?, blocking: Bool?)? {
    guard let argument = arguments.first(where: { $0.hasPrefix(rulesArgument) }),
          let data = Data(base64Encoded: String(argument.dropFirst(rulesArgument.count))) else { return nil }
    let pac = String(decoding: data, as: UTF8.self)
    let start = "  var rules = "
    guard pac.contains("PROXY 127.0.0.1:"), let line = pac.split(separator: "\n").first(where: { $0.hasPrefix(start) }) else { return nil }
    guard let rules = try? JSONDecoder().decode([[String]].self, from: Data(line.dropFirst(start.count).dropLast().utf8)) else { return (nil, nil) }
    let routes = rules.compactMap { rule -> Route? in
        guard rule.count == 2, let port = Int(rule[1]) else { return nil }
        // Only a zone has a single label.
        return Route(domain: rule[0].contains(".") ? rule[0] : "*." + rule[0], port: port)
    }
    // The same routes must give the same script, or the browser may do something else with them.
    guard let blocking = [true, false].first(where: { (try? makePAC(routes: routes, blocking: $0)) == pac }) else { return (nil, nil) }
    return (routes, blocking)
}

/// The arguments a process of this user was started with; empty when it is gone or can't be read.
func processArguments(_ pid: pid_t) -> [String] {
    var name = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 0 else { return [] }
    var buffer = [UInt8](repeating: 0, count: size)
    guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return [] }
    // The number of arguments, the program's path, padding, then the arguments and the environment, each ending in a zero.
    let count = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
    let strings = buffer[4..<size].drop { $0 != 0 }.drop { $0 == 0 }
    return strings.split(separator: 0, maxSplits: max(count, 0), omittingEmptySubsequences: false).prefix(max(count, 0))
        .map { String(decoding: $0, as: UTF8.self) }
}
