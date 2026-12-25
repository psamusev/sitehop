import Foundation

/// What only the running app can add to the report.
struct AppDiagnostics {
    /// How each VPN is doing, in the menu's words, by VPN name.
    var states: [String: String]
    var browser: String
}

/// The text of `--diagnose` and Copy Diagnostics: the state of SiteHop, Docker and the VPNs, safe to paste in public.
/// Everything in it is a number, a date or a word from this file or a fixed list. What comes from outside (Docker's answers,
/// profiles) is matched against known values rather than copied, so a name, address or path can't slip in.
/// `includeSites` adds the names of the sites, and nothing else. Blocking: it asks docker.
func diagnosticsReport(app: AppDiagnostics? = nil, includeSites: Bool = false) -> String {
    let events = EventLog.load()
    let profiles = Settings.all()
    let docker = DockerDiagnostics.gather()
    var lines = [
        "SiteHop diagnostics",
        "Created \(stamp(Date())). All times are UTC.",
        includeSites ? "It includes the names of your sites. Passwords, VPN names and server addresses are left out."
            : "Passwords, VPN names, site names and server addresses are left out.",
        "",
        "SiteHop: \(Updates.currentVersion) (build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?")), \(buildArchitecture) build",
        "App: \(app != nil ? "running" : appState(events))",
        "macOS: \(systemVersion)",
        "Mac: \(isAppleSilicon ? "Apple silicon" : "Intel")",
        "",
        "Docker",
    ]
    lines += docker.lines.map { "  " + $0 }
    lines += ["", "Settings"]
    lines += settingsLines(app).map { "  " + $0 }
    if profiles.isEmpty { lines += ["", "No VPNs"] }
    for (index, profile) in profiles.enumerated() {
        lines += ["", "VPN \(index + 1)"]
        lines += vpnLines(profile.name, profile.settings, state: app?.states[profile.name], docker: docker, events: events,
                          includeSites: includeSites).map { "  " + $0 }
    }
    lines += ["", "Recent events"]
    lines += eventLines(events, ports: profiles.map(\.settings.port)).map { "  " + $0 }
    return lines.joined(separator: "\n")
}

private let stampFormat: DateFormatter = {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    // The Mac's own time zone would say where it is.
    format.timeZone = TimeZone(identifier: "UTC")
    format.dateFormat = "yyyy-MM-dd HH:mm"
    return format
}()

private func stamp(_ date: Date) -> String { stampFormat.string(from: date) }

private var systemVersion: String {
    let version = ProcessInfo.processInfo.operatingSystemVersion
    return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
}

private var buildArchitecture: String {
    #if arch(arm64)
    return "Apple silicon"
    #else
    return "Intel"
    #endif
}

/// The Mac's own processor, also when an Intel build runs through Rosetta.
private var isAppleSilicon: Bool {
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
}

/// Whether the app runs, for a report from the command line: the process of its last start, if it still exists.
private func appState(_ events: [Event]) -> String {
    guard let start = events.lastIndex(where: { $0.kind == .started }) else { return "not running" }
    if events[start...].contains(where: { $0.kind == .quit }) { return "not running" }
    if let pid = events[start].pid, pid > 0 {
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        // Process numbers are used again, so the program's name is checked too.
        if proc_pidpath(pid, &path, UInt32(path.count)) > 0, String(nulTerminated: path).hasSuffix("/SiteHop") { return "running" }
    }
    return "not running, and it didn’t quit normally"
}

private func settingsLines(_ app: AppDiagnostics?) -> [String] {
    let login: String
    switch LoginItem.state {
    case .on: login = "on"
    case .mixed: login = "waiting for approval"
    default: login = "off"
    }
    var lines = [
        "Browser: \(Browser.saved?.name ?? "none installed"), \(BrowserMode.saved == .usual ? "usual profile" : "separate SiteHop profile")",
        "Block listed sites when their VPN is off: \(blocksSitesWithoutVPN ? "on" : "off")",
        "Servers tested at once: \(serversTestedAtOnce)",
        "Open at Login: \(login)",
        "Automatic update checks: \(Updates.isAutomatic ? "on" : "off")",
    ]
    if let app { lines.insert("Browser now: \(app.browser)", at: 1) }
    return lines
}

// MARK: - Docker

private struct DockerDiagnostics {
    var lines: [String] = []
    /// The state of each tunnel's container, by Compose project; nil when the engine doesn't answer.
    var containers: [String: String]?

    static func gather() -> DockerDiagnostics {
        var result = DockerDiagnostics()
        guard let docker = findDocker() else {
            result.lines = ["Command: not found"]
            return result
        }
        let folder = URL(fileURLWithPath: docker).deletingLastPathComponent().path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let usual = toolDirectories.contains(folder) || ["/usr/bin", "/bin"].contains(folder)
        result.lines.append("Command: \(usual ? docker.replacingOccurrences(of: home, with: "~") : "in another folder")")

        let info = answer(["info", "--format", "{{.ServerVersion}}\t{{.OperatingSystem}}\t{{.Name}}"])
        let fields = info?.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) ?? []
        if let version = fields.first, !version.isEmpty {
            result.lines.append("Engine: \(engineName(fields.dropFirst().joined(separator: " "))) \(safeVersion(version)), running")
        } else {
            result.lines.append("Engine: not running, or it doesn’t answer")
        }
        switch dockerCheck() {
        case .ok: result.lines.append("Compose: \(answer(["compose", "version", "--short"]).map(safeVersion) ?? "unknown version")")
        case .problem(let text): result.lines.append("Compose: \(text == composeOutdatedMessage ? "too old" : "missing")")
        case .unknown: result.lines.append("Compose: the check didn’t finish")
        }
        if let image = try? tunnelImageName() {
            let downloaded = info == nil ? "" : answer(["image", "inspect", "--format", "{{.Id}}", image]) == nil ? ", not downloaded" : ", downloaded"
            result.lines.append("Tunnel software: \(image)\(downloaded)")
        }
        if info != nil, let list = answer(["ps", "--all", "--filter", "label=com.docker.compose.service=\(gluetunService)",
                                           "--format", "{{.Label \"com.docker.compose.project\"}}\t{{.State}}\t{{.Status}}"], allowEmpty: true) {
            var containers: [String: String] = [:]
            for line in list.split(whereSeparator: \.isNewline) {
                let fields = line.split(separator: "\t").map(String.init)
                if fields.count == 3 { containers[fields[0]] = containerState(fields[1], fields[2]) }
            }
            result.containers = containers
        }
        return result
    }

    /// What docker printed, or nil when it failed.
    private static func answer(_ arguments: [String], allowEmpty: Bool = false) -> String? {
        guard let result = try? dockerCommand(arguments, timeout: 8), result.status == 0 else { return nil }
        let text = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty && !allowEmpty ? nil : text
    }

    /// The engine's product. Its own answer can be the name of the user's Mac or server.
    private static func engineName(_ text: String) -> String {
        let known = [("docker desktop", "Docker Desktop"), ("docker-desktop", "Docker Desktop"), ("orbstack", "OrbStack"),
                     ("colima", "Colima"), ("rancher", "Rancher Desktop"), ("podman", "Podman"), ("lima", "Lima")]
        return known.first { text.lowercased().contains($0.0) }?.1 ?? "another engine,"
    }

    /// A version number, or "unknown version" for anything else.
    private static func safeVersion(_ text: String) -> String {
        text.wholeMatch(of: /v?\d{1,4}(\.\d{1,4}){1,2}([-+~][A-Za-z0-9.]{1,20})*/) == nil ? "unknown version" : text
    }

    private static func containerState(_ state: String, _ status: String) -> String {
        guard ["created", "running", "paused", "restarting", "removing", "exited", "dead"].contains(state) else { return "unknown" }
        guard state == "running" else { return state }
        return status.contains("(healthy)") ? "running, healthy" : status.contains("(unhealthy)") ? "running, unhealthy"
            : status.contains("starting") ? "running, starting" : "running"
    }
}

// MARK: - VPNs

private func vpnLines(_ name: String, _ settings: ProfileSettings, state: String?, docker: DockerDiagnostics, events: [Event],
                      includeSites: Bool) -> [String] {
    var lines: [String] = []
    if Settings.blocker(name) != nil { lines.append("Settings file: can’t be used (from a newer SiteHop, or unreadable)") }
    if let state { lines.append("State: \(state)") }
    lines.append("Container: \(docker.containers.map { $0[composeProject(name)] ?? "none" } ?? "unknown, the engine doesn’t answer")")
    let source = try? String(contentsOf: ProfileStore.configDirectory(for: name).appendingPathComponent(sourceConfigName), encoding: .utf8)
    lines.append("Protocol: \(vpnProtocols(source ?? "").joined(separator: " and "))")
    let pool = Pool.load(name)
    let domains = settings.domains
    let passed = pool.servers.filter { $0.reachable(for: domains) == true }.count
    lines.append("Servers: \(pool.servers.count), \(pool.servers.filter(\.enabled).count) ticked, \(passed) passed the last check"
                 + (pool.currentNumber.map { "; using server \($0)" } ?? ""))
    let own = events.lastIndex { $0.kind == .vpnRemoved && $0.port == settings.port }.map { events[($0 + 1)...] } ?? events[...]
    lines.append("Last connected: \(own.last { $0.kind == .connected && $0.port == settings.port }.map { stamp($0.at) } ?? "not recorded")")
    guard !domains.isEmpty else { return lines + ["Sites: none, so the VPN is off"] }

    let results = pool.currentServer?.results ?? [:]
    let marks = domains.map { domain -> String in
        if isZone(domain) { return "–" }
        guard let result = results[domain] else { return "…" }
        return result.ok ? "✓" : result.isUnclear ? "?" : "✗"
    }
    let count = { (mark: String) in marks.filter { $0 == mark }.count }
    let zones = count("–")
    lines.append("Sites: \(domains.count - zones) (✓ \(count("✓")), ✗ \(count("✗")), ? \(count("?")), not checked \(count("…")))" + (zones > 0 ? ", and \(zones) whole zone\(zones == 1 ? "" : "s"), never checked" : ""))
    if zones < domains.count { lines.append("Sites last checked: \(domains.compactMap { results[$0]?.at }.max().map(stamp) ?? "never on this server")") }
    if includeSites {
        lines += zip(marks, domains).map { mark, domain in "  \(mark) \(domain)" + (results[domain]?.refused.map { " (HTTP \($0))" } ?? "") }
    }
    return lines
}

/// "UDP", "TCP" or both, from the profile's `proto` and `remote` lines. OpenVPN uses UDP when neither says.
private func vpnProtocols(_ source: String) -> [String] {
    let directives = Pool.directives(source)
    let kind = { (word: String) -> String? in
        word.lowercased().hasPrefix("tcp") ? "TCP" : word.lowercased().hasPrefix("udp") ? "UDP" : nil
    }
    let general = directives.last { $0.count > 1 && $0[0].lowercased() == "proto" }.flatMap { kind($0[1]) } ?? "UDP"
    let remotes = directives.filter { $0.count > 1 && $0[0].lowercased() == "remote" }
        .map { $0.count > 3 ? kind($0[3]) ?? general : general }
    return Set(remotes.isEmpty ? [general] : remotes).sorted()
}

// MARK: - Events

/// The last events, oldest first, with repeats in one line. `ports` are the VPNs' ports in list order, for their numbers.
private func eventLines(_ events: [Event], ports: [Int]) -> [String] {
    guard !events.isEmpty else { return ["none recorded"] }
    var groups: [(event: Event, last: Date, times: Int, text: String)] = []
    var running = false
    for (index, event) in events.enumerated() {
        // A start without a quit before it: SiteHop crashed or was forced to quit.
        let crashed = event.kind == .started && running
        if event.kind == .started { running = true }
        if event.kind == .quit { running = false }
        if !crashed, let previous = groups.last, event.repeats(previous.event) {
            groups[groups.count - 1].times += 1
            groups[groups.count - 1].last = event.at
            continue
        }
        // Events from before a VPN was removed belong to that VPN, not to one that got its port later.
        let removed = events[index...].contains { $0.kind == .vpnRemoved && $0.port == event.port && event.port != nil }
        let vpn = removed ? "A removed VPN" : event.port.flatMap(ports.firstIndex(of:)).map { "VPN \($0 + 1)" } ?? "A VPN"
        groups.append((event, event.at, 1, describe(event, vpn: vpn) + (crashed ? "; it didn’t quit normally before" : "")))
    }
    return groups.suffix(30).map { group in
        "\(stamp(group.event.at))  \(group.text)" + (group.times > 1 ? " (\(group.times) times, last \(stamp(group.last)))" : "")
    }
}

private func describe(_ event: Event, vpn: String) -> String {
    let server = event.server.map { "server \($0)" } ?? "its server"
    let why = event.code.map { code in
        code == .sitesFailed ? "\(event.count.map { "\($0) site\($0 == 1 ? "" : "s")" } ?? "sites") failed" : code.text
    }
    let because = why.map { ": \($0)" } ?? ""
    switch event.kind {
    case .started: return "SiteHop started"
    case .quit: return "SiteHop quit"
    case .connected: return "\(vpn) connected to \(server)"
    case .connectFailed: return "\(vpn) couldn’t connect to \(server)\(because)"
    case .switched: return "\(vpn) switched from \(event.from.map { "server \($0)" } ?? "its server") to \(server)\(because)"
    case .switchFailed: return "\(vpn) didn’t switch servers\(because)"
    case .vpnRemoved: return "A VPN was removed"
    case .networkLost: return "The Mac went offline"
    case .networkBack: return "The network came back or changed"
    case .woke: return "The Mac woke from sleep"
    case .dockerStopped: return "The Docker engine stopped"
    case .dockerBack: return "The Docker engine came back"
    case .fileProblem: return "A settings or server file couldn’t be used"
    case .browserFailed: return "The browser didn’t open\(because)"
    }
}
