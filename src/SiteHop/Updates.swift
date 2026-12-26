import AppKit

let releasesURL = URL(string: "https://api.github.com/repos/psamusev/sitehop/releases/latest")!
let automaticUpdatesKey = "CheckForUpdatesAutomatically"
let updatesAskedKey = "AskedAboutAutomaticUpdates"
let lastUpdateCheckKey = "LastUpdateCheck"
let knownReleaseKey = "KnownNewerRelease"
/// Automatic checks happen at most this often.
let updateCheckInterval: TimeInterval = 24 * 60 * 60

/// A published release that is newer than the running version.
struct Release: Equatable {
    /// The version without a leading "v", such as "1.1.0".
    let version: String
    /// The release page on GitHub.
    let url: URL
    /// The first lines of the release notes, for the menu and the alert.
    let notes: [String]
}

/// What a release answer means for the running version.
enum ReleaseCheck: Equatable {
    case newer(Release)
    /// The latest release is the running version or older, or its tag isn't a plain version.
    case notNewer
    /// A draft or a pre-release is never offered.
    case ignored
}

/// Major, minor and patch of a tag or version such as "v1.2.3" or "1.2.3"; nil for anything else (a suffix, fewer or more parts).
func parseVersion(_ text: String) -> [Int]? {
    var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
    let parts = text.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3 else { return nil }
    let numbers = parts.compactMap { part in part.allSatisfy(\.isASCII) && part.allSatisfy(\.isNumber) ? Int(part) : nil }
    return numbers.count == 3 ? numbers : nil
}

/// Whether the tag names a higher version than `current`. A tag or version that can't be read is not newer.
func isNewer(tag: String, than current: String) -> Bool {
    guard let tagged = parseVersion(tag), let running = parseVersion(current) else { return false }
    return running.lexicographicallyPrecedes(tagged)
}

/// Markdown reduced to plain text: heading marks, bullets, bold and code marks dropped, [text](url) kept as text.
func plainMarkdown(_ line: String) -> String {
    var text = line.trimmingCharacters(in: .whitespaces)
    text = text.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
    text = text.replacingOccurrences(of: #"^(#+|[-*+]|\d+\.)\s+"#, with: "", options: .regularExpression)
    text = text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
    return text.trimmingCharacters(in: .whitespaces)
}

/// The first few lines of the "## Changes" section of the release notes (the release workflow writes it last, after the install
/// boilerplate), as plain text. Sub-headings such as "### Added" are skipped. None when there is no such section.
func releaseNoteLines(_ notes: String, limit: Int = 3) -> [String] {
    var inChanges = false
    var lines: [String] = []
    for raw in notes.components(separatedBy: .newlines) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("## ") || line == "##" {
            inChanges = line.dropFirst(2).trimmingCharacters(in: .whitespaces) == "Changes"
            continue
        }
        guard inChanges, !line.hasPrefix("#") else { continue }
        let text = plainMarkdown(line)
        if text.isEmpty { continue }
        lines.append(text.count > 100 ? String(text.prefix(99)) + "…" : text)
        if lines.count == limit { break }
    }
    return lines
}

struct ReleaseError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Reads GitHub's "latest release" answer and says what it means for `current`. Throws when the answer isn't a release.
func checkRelease(_ data: Data, current: String) throws -> ReleaseCheck {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let tag = object["tag_name"] as? String, !tag.isEmpty,
          let page = object["html_url"] as? String, let url = URL(string: page),
          url.scheme == "https", url.host == "github.com"
    else { throw ReleaseError("GitHub’s answer isn’t a release.") }
    if object["draft"] as? Bool == true || object["prerelease"] as? Bool == true { return .ignored }
    guard isNewer(tag: tag, than: current), let version = parseVersion(tag) else { return .notNewer }
    return .newer(Release(version: version.map(String.init).joined(separator: "."), url: url,
                          notes: releaseNoteLines(object["body"] as? String ?? "")))
}

/// Shows an alert of its own on the next pass of the run loop. Shown from a block on the main queue, it would hold up every
/// other one until it closes, and with them the checks, the VPNs' states and the switches.
@MainActor func showAlert(_ alert: NSAlert, then answer: (@MainActor (NSApplication.ModalResponse) -> Void)? = nil) {
    RunLoop.main.perform(inModes: [.common]) {
        MainActor.assumeIsolated {
            let response = alert.runModal()
            answer?(response)
        }
    }
}

/// Looks for a newer release on GitHub and tells the user. Never downloads or installs anything. Main thread only.
@MainActor final class Updates {
    static let shared = Updates()

    nonisolated static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    private let defaults = UserDefaults.standard
    private var checking = false
    private var timer: Timer?

    /// Whether automatic checks are on, readable from any thread, such as for the diagnostics report.
    nonisolated static var isAutomatic: Bool { UserDefaults.standard.bool(forKey: automaticUpdatesKey) }

    var automatic: Bool {
        get { Updates.isAutomatic }
        set {
            defaults.set(newValue, forKey: automaticUpdatesKey)
            NotificationCenter.default.post(name: settingsChangedNotification, object: nil)
            if newValue { checkIfDue() }
        }
    }

    /// The newer release found earlier, if the running version is still older than it.
    var available: Release? {
        guard let stored = defaults.dictionary(forKey: knownReleaseKey), let version = stored["version"] as? String,
              let page = stored["url"] as? String, let url = URL(string: page), url.host == "github.com",
              isNewer(tag: version, than: Updates.currentVersion) else { return nil }
        return Release(version: version, url: url, notes: stored["notes"] as? [String] ?? [])
    }

    private func remember(_ release: Release?) {
        if let release {
            defaults.set(["version": release.version, "url": release.url.absoluteString, "notes": release.notes], forKey: knownReleaseKey)
        } else {
            defaults.removeObject(forKey: knownReleaseKey)
        }
    }

    /// Starts the hourly look at whether a daily check is due, and checks now if it is.
    func start() {
        // A timer scheduled here fires on the main run loop.
        timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
        checkIfDue()
    }

    /// Checks quietly when automatic checks are on and the last one is a day old.
    func checkIfDue() {
        guard automatic, !checking else { return }
        if let last = defaults.object(forKey: lastUpdateCheckKey) as? Date,
           last <= Date(), Date().timeIntervalSince(last) < updateCheckInterval { return }
        run()
    }

    /// A check the user asked for: always answers in an alert. If a check is already running, it gives the answer.
    func checkAndTell() {
        run(userAsked: true)
    }

    private var answerWanted = false

    private func run(userAsked: Bool = false) {
        if userAsked { answerWanted = true }
        guard !checking else { return }
        fetch { [weak self] result in
            guard let self else { return }
            let tell = self.answerWanted
            self.answerWanted = false
            // An automatic check fails quietly: no network, a rate limit or a bad answer leaves what is known as it is.
            if case .success(let check) = result { self.apply(check) }
            if tell { self.tell(result) }
        }
    }

    private func tell(_ result: Result<ReleaseCheck, Error>) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        switch result {
        case .failure(let error):
            alert.messageText = "Couldn’t check for updates"
            alert.informativeText = error.localizedDescription
        case .success(.newer(let release)):
            alert.messageText = "SiteHop \(release.version) is available"
            alert.informativeText = (["You have \(Updates.currentVersion)."] + release.notes).joined(separator: "\n")
            alert.addButton(withTitle: "Download…")
            alert.addButton(withTitle: "Later")
            showAlert(alert) { if $0 == .alertFirstButtonReturn { NSWorkspace.shared.open(release.url) } }
            return
        case .success:
            alert.messageText = "SiteHop is up to date"
            alert.informativeText = "You have version \(Updates.currentVersion)."
        }
        showAlert(alert)
    }

    /// Notes that a browser launched successfully, so the question about automatic checks is due the next time the user opens the menu or window.
    func launchSucceeded() {
        if !defaults.bool(forKey: updatesAskedKey) { offerPending = true }
    }

    private var offerPending = false
    private var asking = false

    /// Asks once, after a successful launch, whether to check automatically. Called when the user opens the menu or the window;
    /// does nothing while another alert or sheet is up. Shown as a sheet on the window when it is open, else as an alert.
    func offerIfPending(window: NSWindow?) {
        guard offerPending, !asking, !checking, !defaults.bool(forKey: updatesAskedKey),
              NSApp.modalWindow == nil, !NSApp.windows.contains(where: { $0.attachedSheet != nil }) else { return }
        offerPending = false
        asking = true
        defaults.set(true, forKey: updatesAskedKey)
        let alert = NSAlert()
        alert.messageText = "Check for SiteHop updates automatically?"
        alert.informativeText = "SiteHop would ask GitHub for the latest release when it starts and then once a day at most. GitHub sees your IP address and the request itself: SiteHop’s name and version and your system’s standard request headers. SiteHop sends no identifiers, profiles or domains, and never downloads or installs anything. You can change this any time in SiteHop’s Settings."
        alert.addButton(withTitle: "Check Automatically")
        alert.addButton(withTitle: "Don’t Check")
        let answer: @MainActor (NSApplication.ModalResponse) -> Void = { [weak self] response in
            self?.asking = false
            self?.automatic = response == .alertFirstButtonReturn
        }
        if let window, window.isVisible {
            alert.beginSheetModal(for: window, completionHandler: answer)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            showAlert(alert, then: answer)
        }
    }

    func download() {
        if let release = available { NSWorkspace.shared.open(release.url) }
    }

    private func apply(_ check: ReleaseCheck) {
        switch check {
        case .newer(let release): remember(release)
        case .notNewer, .ignored: remember(nil)
        }
    }

    /// One request to GitHub: no cookies, no cache, no identifiers beyond the app name and version. Calls back on the main thread.
    private func fetch(_ done: @escaping @MainActor (Result<ReleaseCheck, Error>) -> Void) {
        checking = true
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpCookieStorage = nil
        var request = URLRequest(url: releasesURL, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpShouldHandleCookies = false
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("SiteHop/\(Updates.currentVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        let current = Updates.currentVersion
        let session = URLSession(configuration: configuration)
        session.dataTask(with: request) { data, response, error in
            let result: Result<ReleaseCheck, Error>
            var answered = false
            if let error {
                result = .failure(ReleaseError("GitHub can’t be reached: \(error.localizedDescription)"))
            } else if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
                answered = true
                switch status {
                case 403, 429: result = .failure(ReleaseError("GitHub is limiting requests right now. Try again later."))
                case 404: result = .failure(ReleaseError("GitHub has no published release yet."))
                default: result = .failure(ReleaseError("GitHub answered with HTTP \(status)."))
                }
            } else {
                answered = true
                result = Result { try checkRelease(data ?? Data(), current: current) }
            }
            session.finishTasksAndInvalidate()
            DispatchQueue.main.async {
                self.checking = false
                // Only an answer counts as a check; a failed attempt is retried by the hourly timer.
                if answered { self.defaults.set(Date(), forKey: lastUpdateCheckKey) }
                done(result)
            }
        }.resume()
    }
}
