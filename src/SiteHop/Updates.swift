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

/// The first few lines of release notes: markdown heading marks and empty lines dropped, long lines cut.
func releaseNoteLines(_ notes: String, limit: Int = 3) -> [String] {
    let lines = notes.components(separatedBy: .newlines).compactMap { line -> String? in
        let text = line.trimmingCharacters(in: CharacterSet(charactersIn: "# \t\r"))
        return text.isEmpty ? nil : (text.count > 100 ? String(text.prefix(99)) + "…" : text)
    }
    return Array(lines.prefix(limit))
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

/// Looks for a newer release on GitHub and tells the user. Never downloads or installs anything.
final class Updates {
    static let shared = Updates()

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    private let defaults = UserDefaults.standard
    private var checking = false
    private var timer: Timer?
    /// Called on the main thread when the known newer release changes.
    var onChange: (() -> Void)?

    var automatic: Bool {
        get { defaults.bool(forKey: automaticUpdatesKey) }
        set {
            defaults.set(newValue, forKey: automaticUpdatesKey)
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
        onChange?()
    }

    /// Starts the hourly look at whether a daily check is due, and checks now if it is.
    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in self?.checkIfDue() }
        checkIfDue()
    }

    /// Checks quietly when automatic checks are on and the last one is a day old.
    func checkIfDue() {
        guard automatic, !checking else { return }
        if let last = defaults.object(forKey: lastUpdateCheckKey) as? Date,
           last <= Date(), Date().timeIntervalSince(last) < updateCheckInterval { return }
        fetch { [weak self] result in
            // Fails quietly: no network, a rate limit or a bad answer leaves what is known as it is.
            if case .success(let check) = result { self?.apply(check) }
        }
    }

    /// Asks once whether to check automatically; the answer is kept either way.
    func askAboutAutomaticChecks() {
        guard !defaults.bool(forKey: updatesAskedKey) else { return }
        defaults.set(true, forKey: updatesAskedKey)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Check for SiteHop updates automatically?"
        alert.informativeText = "SiteHop would contact GitHub once a day to see whether a newer version exists, and send nothing else: no identifiers, only the request itself. It never downloads or installs anything. You can change this later with Check Automatically in the menu bar menu."
        alert.addButton(withTitle: "Check Automatically")
        alert.addButton(withTitle: "Don’t Check")
        automatic = alert.runModal() == .alertFirstButtonReturn
    }

    /// A check the user asked for: always answers in an alert.
    func checkAndTell() {
        guard !checking else { return }
        fetch { [weak self] result in
            guard let self else { return }
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            switch result {
            case .failure(let error):
                alert.messageText = "Couldn’t check for updates"
                alert.informativeText = error.localizedDescription
            case .success(let check):
                self.apply(check)
                if case .newer(let release) = check {
                    alert.messageText = "SiteHop \(release.version) is available"
                    alert.informativeText = (["You have \(Updates.currentVersion)."] + release.notes).joined(separator: "\n")
                    alert.addButton(withTitle: "Download…")
                    alert.addButton(withTitle: "Later")
                    if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(release.url) }
                    return
                }
                alert.messageText = "SiteHop is up to date"
                alert.informativeText = "You have version \(Updates.currentVersion)."
            }
            alert.runModal()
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
    private func fetch(_ done: @escaping (Result<ReleaseCheck, Error>) -> Void) {
        checking = true
        defaults.set(Date(), forKey: lastUpdateCheckKey)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpCookieStorage = nil
        var request = URLRequest(url: releasesURL, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpShouldHandleCookies = false
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("SiteHop/\(Updates.currentVersion)", forHTTPHeaderField: "User-Agent")
        let current = Updates.currentVersion
        let session = URLSession(configuration: configuration)
        session.dataTask(with: request) { data, response, error in
            let result: Result<ReleaseCheck, Error>
            if let error {
                result = .failure(ReleaseError("GitHub can’t be reached: \(error.localizedDescription)"))
            } else if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
                switch status {
                case 403, 429: result = .failure(ReleaseError("GitHub is limiting requests right now. Try again later."))
                case 404: result = .failure(ReleaseError("GitHub has no published release yet."))
                default: result = .failure(ReleaseError("GitHub answered with HTTP \(status)."))
                }
            } else {
                result = Result { try checkRelease(data ?? Data(), current: current) }
            }
            session.finishTasksAndInvalidate()
            DispatchQueue.main.async {
                self.checking = false
                done(result)
            }
        }.resume()
    }
}
