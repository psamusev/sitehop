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
        return arguments + ["--proxy-pac-url=data:application/x-ns-proxy-autoconfig;base64,\(Data(pac.utf8).base64EncodedString())"]
    }
}
