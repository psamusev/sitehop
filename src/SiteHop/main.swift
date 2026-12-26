import AppKit

func fail(_ error: Error) -> Never {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}

let arguments = Array(CommandLine.arguments.dropFirst())

/// The profile named after the command, or the one selected in the window; nil when there is none.
/// A name that isn't an imported profile ends the program with a message.
func profileArgument() -> String? {
    guard arguments.count > 1 else { return ProfileStore.selected }
    guard ProfileStore.names().contains(arguments[1]) else {
        fail(SetupError("There is no profile “\(arguments[1])”. See --list-profiles."))
    }
    return arguments[1]
}

/// Ends the program with the message the window's banner shows when docker or Compose is missing.
func requireDocker() {
    if let problem = dockerProblem() { fail(SetupError(problem)) }
}

// Print each line as it comes, also when the output goes to a file or pipe.
setvbuf(stdout, nil, _IOLBF, 0)
switch arguments.first {
case "--print-pac":
    do {
        let input = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        print(try makePAC(parseDomains(input), blocking: blocksSitesWithoutVPN))
    } catch { fail(error) }

case "--list-profiles":
    // * marks the profile the window shows; each line has the tunnel's port and the number of domains.
    let selected = ProfileStore.selected
    for (name, settings) in Settings.all() {
        let domains = settings.domains.isEmpty ? "off, no domains" : "\(settings.domains.count) domain\(settings.domains.count == 1 ? "" : "s")"
        print("\(name == selected ? "*" : " ") \(name)  port \(settings.port)  \(domains)")
        let pending = Pool.uncheckedDomains(name, settings.domains)
        if !pending.isEmpty { print("    not checked yet: \(listDomains(pending)). Run --check-domains \(name), or right-click the VPN in the window and choose Check Sites.") }
    }
    for overlap in overlaps(Settings.all()) {
        print("warning: \(overlap.domain) is in \(overlap.profiles.joined(separator: ", ")); \(overlap.profiles[0]) carries it")
    }

case "--set-domains":
    // --set-domains <name>: the profile's domains from stdin, one per line. An empty list turns the profile off.
    do {
        guard arguments.count >= 2, ProfileStore.names().contains(arguments[1]) else {
            throw SetupError("Usage: --set-domains <profile> < domains")
        }
        let input = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        var settings = Settings.load(arguments[1])
        let before = settings.domains
        settings.domains = try parseDomains(input, allowEmpty: true)
        try Settings.save(settings, arguments[1])
        Pool.pruneResults(arguments[1], keeping: settings.domains)
        print("\(arguments[1]): \(settings.domains.count) domains on port \(settings.port)")
        let change = DomainChange(from: before, to: settings.domains)
        if let summary = change.summary {
            print("\(summary).")
            if !withoutZones(change.added).isEmpty { print("Not checked yet: run --check-domains \(arguments[1]), or right-click the VPN in the window and choose Check Sites.") }
            print("A browser started from SiteHop keeps its old rules until you relaunch it from SiteHop.")
        }
    } catch { fail(error) }

case "--print-profiles-pac":
    // The PAC the browser gets: every profile's domains, each to its own tunnel's port.
    do { print(try makePAC(routes: routes(Settings.active()), blocking: blocksSitesWithoutVPN)) } catch { fail(error) }

case "--print-browser-arguments":
    // --print-browser-arguments usual|separate: the arguments the browser is launched with, one per line.
    do {
        guard arguments.count > 1, let mode = BrowserMode(rawValue: arguments[1]) else {
            throw SetupError("Usage: --print-browser-arguments usual|separate")
        }
        let pac = try makePAC(routes: routes(Settings.active()), blocking: blocksSitesWithoutVPN)
        print(Browser.known[0].arguments(mode: mode, pac: pac).joined(separator: "\n"))
    } catch { fail(error) }

case "--convert-profile":
    // --convert-profile <file.ovpn|file.zip> [profile inside zip]
    do {
        guard arguments.count >= 2 else { throw SetupError("Usage: --convert-profile <file.ovpn|file.zip> [profile in zip]") }
        let source = try ProfileSource(url: URL(fileURLWithPath: arguments[1]))
        defer { source.cleanup() }
        let profile = arguments.count > 2
            ? source.profiles.first { source.label(for: $0) == arguments[2] } : source.profiles.first
        guard let profile, arguments.count > 2 || source.profiles.count == 1 else {
            throw SetupError("Choose a profile: " + source.profiles.map(source.label(for:)).joined(separator: ", "))
        }
        let converted = try convertProfile(at: profile, within: source.root)
        print(converted.config)
        for file in converted.files { FileHandle.standardError.write(Data("file \(file.name)\n".utf8)) }
        if converted.needsCredentials { FileHandle.standardError.write(Data("needs credentials\n".utf8)) }
    } catch { fail(error) }

case "--import-profile":
    // --import-profile <file.ovpn|file.zip> <name> [profile inside zip]; username and password on stdin lines.
    do {
        guard arguments.count >= 3 else {
            throw SetupError("Usage: --import-profile <file.ovpn|file.zip> <name> [profile in zip] < credentials")
        }
        let source = try ProfileSource(url: URL(fileURLWithPath: arguments[1]))
        defer { source.cleanup() }
        let profile = arguments.count > 3
            ? source.profiles.first { source.label(for: $0) == arguments[3] } : source.profiles.first
        guard let profile, arguments.count > 3 || source.profiles.count == 1 else {
            throw SetupError("Choose a profile: " + source.profiles.map(source.label(for:)).joined(separator: ", "))
        }
        let input = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
            .components(separatedBy: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\r")) }
        let name = ProfileStore.cleanName(arguments[2])
        try ProfileStore.save(try convertProfile(at: profile, within: source.root), as: name,
                              user: input.first ?? "", password: input.count > 1 ? input[1] : "")
        if UserDefaults.standard.string(forKey: selectedProfileKey) == nil { ProfileStore.selected = name }
        print("Imported \(name)")
    } catch { fail(error) }

case "--set-credentials":
    // --set-credentials <name>: the new username and password on stdin lines, as for --import-profile.
    do {
        guard arguments.count >= 2 else { throw SetupError("Usage: --set-credentials <profile> < credentials") }
        let input = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
            .components(separatedBy: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\r")) }
        try ProfileStore.setCredentials(arguments[1], user: input.first ?? "", password: input.count > 1 ? input[1] : "")
        print("Changed the credentials of \(arguments[1])")
    } catch { fail(error) }

case "--rename-profile":
    // --rename-profile <name> <new name>: keeps the domains, port, credentials and servers.
    do {
        guard arguments.count >= 3 else { throw SetupError("Usage: --rename-profile <name> <new name>") }
        let newName = ProfileStore.cleanName(arguments[2])
        if let warning = try ProfileStore.rename(arguments[1], to: newName) { print("Warning: \(warning)") }
        print("Renamed \(arguments[1]) to \(newName)")
    } catch { fail(error) }

case "--site-host":
    // --site-host <text>: the site that "Add a site" makes of a typed domain or pasted link.
    do {
        guard arguments.count >= 2 else { throw SetupError("Usage: --site-host <text>") }
        print(try siteHost(arguments[1]))
    } catch { fail(error) }

case "--which":
    // --which <host or link>: which profile the browser sends it through, and the profiles that list the same domain.
    do {
        guard arguments.count == 2 else { throw SetupError("Usage: --which <host or link>") }
        let host = try lookupHost(arguments[1])
        guard !isZone(host) else { throw SetupError("\(host) is a whole zone. Give a host in it, such as example\(host.dropFirst()).") }
        let profiles = Settings.active()
        print(describeRoute(host, in: profiles))
        if let route = matchingRoute(host, in: routes(profiles)),
           let overlap = overlaps(profiles).first(where: { $0.domain == route.domain }) {
            print("\(route.domain) is also in \(overlap.profiles.dropFirst().joined(separator: ", ")); \(overlap.profiles[0]) comes first")
        }
    } catch { fail(error) }

case "--delete-profile":
    // --delete-profile <name>: remove the profile's tunnel (if the engine runs) and its folder. Never starts the engine.
    do {
        guard arguments.count == 2 else { throw SetupError("Usage: --delete-profile <profile>") }
        guard ProfileStore.names().contains(arguments[1]) else {
            throw SetupError("There is no profile “\(arguments[1])”. See --list-profiles.")
        }
        if let warning = try ProfileStore.delete(arguments[1]) {
            FileHandle.standardError.write(Data("warning: the tunnel of “\(arguments[1])” was not removed: \(warning)\n".utf8))
        }
        print("Deleted \(arguments[1])")
    } catch { fail(error) }

case "--servers":
    // --servers [name]: the profile's server list. * marks the server in use, [x] a ticked server.
    do {
        guard let profile = profileArgument() else {
            throw SetupError("Import an OpenVPN profile first.")
        }
        let pool = try Pool.refresh(profile)
        let domains = Settings.load(profile).domains
        for server in pool.servers {
            let result: String
            switch server.reachable(for: domains) {
            case true?: result = "ok"
            case false?: result = server.error.map { "tunnel failed: \($0)" } ?? "failed: " + server.failed(in: domains).joined(separator: ", ")
            case nil:
                let missing = server.unchecked(in: domains)
                result = missing.count == withoutZones(domains).count ? "not tested" : "not tested yet: " + missing.joined(separator: ", ")
            }
            print("\(server.address == pool.current ? "*" : " ") [\(server.enabled ? "x" : " ")] \(server.address)  \(result)\(server.inDNS ? "" : "  (not currently listed)")")
        }
    } catch { fail(error) }

case "--tick-servers":
    // --tick-servers <name> <address>...: tick exactly these servers.
    do {
        guard arguments.count >= 3 else { throw SetupError("Usage: --tick-servers <name> <address>...") }
        let wanted = Set(arguments.dropFirst(2))
        try Pool.refresh(arguments[1])
        try Pool.update(arguments[1]) { pool in
            for index in pool.servers.indices { pool.servers[index].enabled = wanted.contains(pool.servers[index].address) }
        }
    } catch { fail(error) }

case "--test-servers":
    // --test-servers [name]: test every server with the saved domain list in temporary containers, tick those that pass,
    // then move the tunnel to one of them.
    requireDocker()
    do {
        guard let profile = profileArgument() else {
            throw SetupError("Import an OpenVPN profile first.")
        }
        let domains = Settings.load(profile).domains
        guard !domains.isEmpty else { throw SetupError("“\(profile)” has no domains. Set them with --set-domains.") }
        let addresses = try Pool.refresh(profile).servers.map(\.address)
        let before = Pool.load(profile).current
        Interrupt.watch()
        var paused = false
        let (passed, problem) = runServerTests(profile: profile, addresses: addresses, domains: domains, stopAtFirstPass: false,
                                   cancelled: { Interrupt.requested != 0 },
                                   downloadProgress: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) },
                                   pausing: { pause in
            paused = pause != nil
            FileHandle.standardError.write(Data(((pause?.text ?? "The VPN is back.") + "\n").utf8))
        }) { index, address, result in
            guard let result else { return }
            let outcome = result.reachable(for: domains) == true ? "ok"
                : result.error.map { "tunnel failed: \($0)" } ?? "failed: " + result.failed(in: domains).joined(separator: ", ")
            print("\(index + 1)/\(addresses.count) \(address)  \(outcome)")
        }
        if Interrupt.requested != 0 {
            if paused { try startGluetun(profile: profile, address: before) }
            FileHandle.standardError.write(Data("Stopped. The ticks and the running tunnel are as they were.\n".utf8))
            exit(130)
        }
        Interrupt.stopWatching()
        if let problem {
            if paused, problem.code != .engineStopped { try startGluetun(profile: profile, address: before) }
            throw SetupError("The test ended early, so the ticks are as they were. \(problem.message)", problem.code)
        }
        let count = try tickReachableServers(profile: profile, domains: domains)
        let next = serverAfterTest(Pool.load(profile), passed: passed?.address, before: before, domains: domains, stay: true)
        try startGluetun(profile: profile, address: next,
                         progress: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) })
        print(count == 0 ? "No server loads every domain; ticks unchanged." : "\(count) servers ticked; using \(Pool.load(profile).current ?? "?")")
    } catch { fail(error) }

case "--print-runtime-config":
    // --print-runtime-config [name] [address]
    do {
        guard let profile = profileArgument() else {
            throw SetupError("Import an OpenVPN profile first.")
        }
        try writeRuntimeConfig(profile: profile, address: arguments.count > 2 ? arguments[2] : nil)
        print(try String(contentsOf: ProfileStore.configDirectory(for: profile).appendingPathComponent(profileConfigName),
                         encoding: .utf8))
    } catch { fail(error) }

case "--check-domains":
    // --check-domains [name]: the profile's domains through its tunnel and directly. The tunnel must be running.
    do {
        guard let profile = profileArgument() else {
            throw SetupError("Import an OpenVPN profile first.")
        }
        let settings = Settings.load(profile)
        guard !settings.domains.isEmpty else { throw SetupError("“\(profile)” has no domains. Set them with --set-domains.") }
        let sites = withoutZones(settings.domains)
        let zones = settings.domains.filter(isZone)
        let done = DispatchSemaphore(value: 0)
        let checked = ResultBox<DomainReport>()
        checkDomains(sites, port: settings.port) {
            checked.value = $0
            done.signal()
        }
        done.wait()
        let report = checked.value!
        if !sites.isEmpty { print(([report.summary] + report.lines).joined(separator: "\n")) }
        for zone in zones { print("– \(zone): not checked, because it is every \(zone.dropFirst()) site") }
        // Results are stored only when the tunnel answered: a domain passed or refused, or the exit address could be fetched.
        // With only zones, the exit address alone tells. With the tunnel stopped every domain fails, and that says nothing about the server.
        var answered = report.failed.count < sites.count || !report.refused.isEmpty
        if !answered {
            let exitDone = DispatchSemaphore(value: 0)
            let address = ResultBox<String>()
            fetchExit(port: settings.port) { address.value = $0; exitDone.signal() }
            exitDone.wait()
            answered = address.value != nil
        }
        if answered {
            if FileManager.default.fileExists(atPath: Pool.url(profile).path) { try? Pool.update(profile) { pool in
                guard let index = pool.servers.firstIndex(where: { $0.address == pool.current }) else { return }
                pool.record(at: index, domains: sites, failed: report.failed, refused: report.refused)
            } }
        } else {
            FileHandle.standardError.write(Data("The tunnel of “\(profile)” doesn’t answer, so the results weren’t saved. Start it with --check-backend.\n".utf8))
        }
        let unclear = Set(answered ? Pool.load(profile).currentServer?.unclear(in: settings.domains) ?? [] : [])
        if !unclear.isEmpty {
            print("Every server tried gets a refusal from \(unclear.sorted().joined(separator: ", ")), so it doesn’t count as failing. Try it in the browser.")
        }
        if sites.isEmpty, answered { print("The tunnel works.") }
        exit(report.failed.allSatisfy(unclear.contains) && (answered || !sites.isEmpty) ? 0 : 1)
    } catch { fail(error) }

case "--exit":
    // --exit [name]: the public address and place the profile's running tunnel leaves from.
    guard let profile = profileArgument() else {
        fail(SetupError("Import an OpenVPN profile first."))
    }
    let done = DispatchSemaphore(value: 0)
    let address = ResultBox<String>()
    fetchExit(port: Settings.load(profile).port) { address.value = $0; done.signal() }
    done.wait()
    guard let exitText = address.value else { fail(SetupError("The exit can’t be found. Is the tunnel of “\(profile)” running?")) }
    print(exitText)

case "--check-backend":
    requireDocker()
    do {
        guard let profile = profileArgument() else {
            throw SetupError("Import an OpenVPN profile first.")
        }
        try startTunnel(profile: profile, progress: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) })
        print("Gluetun healthy at 127.0.0.1:\(Settings.load(profile).port) through \(profile), project \(composeProject(profile))")
    } catch { fail(error) }

case "--print-leftover-tunnels":
    // Reads project names, one per line, from standard input and prints those a cleanup would remove. Needs no Docker.
    var listed: [String] = []
    while let line = readLine() { listed.append(line.trimmingCharacters(in: .whitespaces)) }
    let owners = tunnelOwners()
    leftoverTunnelProjects(listed: listed, keep: neededTunnelProjects())
        .filter { !isRunningTest($0, owners: owners) }.forEach { print($0) }

case "--overall-state":
    // Reads one profile health per line (off, stopped, working, ok, failing) and prints the menu bar icon's state.
    var healths: [ProfileHealth] = []
    while let line = readLine() {
        let word = line.trimmingCharacters(in: .whitespaces)
        if word.isEmpty { continue }
        guard let health = ProfileHealth(rawValue: word) else { fail(SetupError("Unknown health “\(word)”.")) }
        healths.append(health)
    }
    print(overallState(healths).rawValue)

case "--quit-plan":
    // Reads "<reason> <browser|none>" per line, where reason is user, logout, restart, shutdown or a four-character
    // quit reason code, and prints what quitting would do.
    while let line = readLine() {
        let words = line.split(separator: " ").map(String.init)
        guard words.count == 2, ["browser", "none"].contains(words[1]) else { fail(SetupError("Expected “<reason> <browser|none>”.")) }
        let codes = ["logout": "logo", "restart": "rest", "shutdown": "shut"]
        let reason = codes[words[0]] ?? words[0]
        print(quitPlan(systemQuit: isSystemQuitReason(reason), browserRunning: words[1] == "browser").rawValue)
    }

case "--compare-versions":
    // --compare-versions <tag> <current>: prints "newer" when the tag is a higher version than the running one, else "not newer".
    guard arguments.count == 3 else { fail(SetupError("Usage: --compare-versions <tag> <current>")) }
    print(isNewer(tag: arguments[1], than: arguments[2]) ? "newer" : "not newer")

case "--check-release":
    // --check-release <current>: reads GitHub's latest-release JSON from standard input. Prints "newer <version> <url>" followed by
    // "note <line>" for each release note line, or "not newer", or "ignored" (a draft or pre-release). Never uses the network.
    do {
        guard arguments.count == 2 else { throw SetupError("Usage: --check-release <current version> < release.json") }
        switch try checkRelease(FileHandle.standardInput.readDataToEndOfFile(), current: arguments[1]) {
        case .newer(let release):
            print("newer \(release.version) \(release.url.absoluteString)")
            release.notes.forEach { print("note \($0)") }
        case .notNewer: print("not newer")
        case .ignored: print("ignored")
        }
    } catch { fail(error) }

case "--describe-pull-failure":
    // Reads the output of a failed `docker compose pull` from standard input and prints the message the window would show.
    print(describePullFailure(String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)))

case "--diagnose":
    // --diagnose [--include-sites]: the report to attach to a bug report. Leaves out names and addresses.
    guard arguments.dropFirst().allSatisfy({ $0 == "--include-sites" }) else { fail(SetupError("Usage: --diagnose [--include-sites]")) }
    print(diagnosticsReport(includeSites: arguments.contains("--include-sites")))

case "--clean-up-tunnels":
    let removed = cleanUpLeftoverTunnels()
    print(removed.isEmpty ? "No leftover tunnels (or a Docker engine isn’t running)" : "Removed " + removed.joined(separator: ", "))

case "--stop-backend":
    requireDocker()
    do {
        guard let profile = profileArgument() else {
            throw SetupError("Import an OpenVPN profile first.")
        }
        try stopGluetun(profile: profile)
        print("Gluetun stopped")
    } catch { fail(error) }

default:
    // One SiteHop at a time: a second copy, such as one left in Downloads, would run the same VPNs and browser.
    // Opening the copy that already runs brings its window forward instead.
    if let running = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        .first(where: { $0 != NSRunningApplication.current && !$0.isTerminated }) {
        if let url = running.bundleURL {
            let opened = DispatchSemaphore(value: 0)
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in opened.signal() }
            _ = opened.wait(timeout: .now() + 5)
        }
        exit(0)
    }
    let app = NSApplication.shared
    let launcher = Launcher()
    // A menu bar app: no Dock icon (LSUIElement in Info.plist says the same).
    app.setActivationPolicy(.accessory)
    app.delegate = launcher
    app.run()
}
