import Foundation

/// Where the container sees the selected profile's folder (see gluetun/compose.yaml).
let containerProfilePath = "/gluetun/profile"
/// The imported profile, with server host names as the provider wrote them.
let sourceConfigName = "profile.source.conf"
/// What Gluetun reads: the source with each `remote` host resolved to an IPv4 address, rewritten at every start.
let profileConfigName = "profile.conf"
let maxProfileFileSize = 1_000_000
let maxArchiveSize: Int64 = 50_000_000
let maxArchiveEntries = 2_000

/// Directives whose argument is a file OpenVPN reads. Each file is copied next to profile.conf.
let fileDirectives: Set<String> = ["ca", "cert", "key", "tls-auth", "tls-crypt", "tls-crypt-v2",
                                           "pkcs12", "crl-verify", "dh", "extra-certs", "secret"]
/// Directives that make OpenVPN run a program. Imported profiles may not use them.
let scriptDirectives: Set<String> = ["up", "down", "route-up", "route-pre-down", "ipchange",
                                             "client-connect", "client-disconnect", "learn-address",
                                             "tls-verify", "auth-user-pass-verify", "plugin"]

struct ConvertedProfile {
    var config: String
    var files: [(source: URL, name: String)]
    var needsCredentials: Bool
}

func safeFileName(_ name: String) -> String {
    var result = String(name.unicodeScalars.map { scalar -> Character in
        CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-").contains(scalar)
            ? Character(scalar) : "_"
    })
    if result.hasPrefix(".") { result = "_" + result }
    return result.isEmpty ? "file" : String(result.prefix(100))
}

func splitPathArgument(_ text: String, directive: String) throws -> (path: String, rest: String) {
    if text.hasPrefix("\"") {
        let body = text.dropFirst()
        guard let close = body.firstIndex(of: "\"") else {
            throw SetupError("The profile’s \(directive) line has an unmatched quote.")
        }
        return (String(body[..<close]), body[body.index(after: close)...].trimmingCharacters(in: .whitespaces))
    }
    let end = text.firstIndex(where: \.isWhitespace) ?? text.endIndex
    let path = String(text[..<end])
    guard !path.isEmpty else { throw SetupError("The profile’s \(directive) line has no file name.") }
    return (path, text[end...].trimmingCharacters(in: .whitespaces))
}

func isInside(_ url: URL, _ root: URL) -> Bool {
    let path = url.resolvingSymlinksInPath().standardizedFileURL.path
    let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
    return path.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/")
}

/// Rewrites an OpenVPN client profile for Gluetun's custom provider.
/// File references move to the container's profile folder; inline blocks stay as they are.
/// When `root` is set (a profile from an archive), referenced files must stay inside it.
func convertProfile(at url: URL, within root: URL? = nil) throws -> ConvertedProfile {
    let data = try Data(contentsOf: url)
    guard data.count <= maxProfileFileSize else { throw SetupError("The profile is larger than 1 MB.") }
    guard let text = String(data: data, encoding: .utf8) else {
        throw SetupError("The profile isn’t a UTF-8 text file.")
    }
    let base = url.deletingLastPathComponent()
    var output: [String] = []
    var files: [(source: URL, name: String)] = []
    var usedNames: [String: URL] = [profileConfigName: URL(fileURLWithPath: "/dev/null"),
                                    sourceConfigName: URL(fileURLWithPath: "/dev/null")]
    var inlineBlock: String?
    var hasRemote = false
    var needsCredentials = false

    for rawLine in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        if let block = inlineBlock {
            output.append(rawLine)
            if line.lowercased() == "</\(block)>" { inlineBlock = nil }
            continue
        }
        if line.hasPrefix("<"), line.hasSuffix(">"), !line.hasPrefix("</"), line.count > 2 {
            inlineBlock = String(line.dropFirst().dropLast()).lowercased()
            output.append(rawLine)
            continue
        }
        if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") {
            output.append(rawLine)
            continue
        }
        let directiveEnd = line.firstIndex(where: \.isWhitespace) ?? line.endIndex
        let directive = line[..<directiveEnd].lowercased()
        let argument = line[directiveEnd...].trimmingCharacters(in: .whitespaces)
        if scriptDirectives.contains(directive) {
            throw SetupError("The profile runs a program with “\(directive)”. SiteHop doesn’t import profiles that run programs.")
        }
        if directive == "remote" { hasRemote = true }
        if directive == "auth-user-pass" {
            // Gluetun supplies the credentials from its secret files.
            needsCredentials = true
            output.append("auth-user-pass")
            continue
        }
        guard fileDirectives.contains(directive) else {
            output.append(rawLine)
            continue
        }
        let (path, rest) = try splitPathArgument(argument, directive: directive)
        if path == "[inline]" {
            output.append(rawLine)
            continue
        }
        let source = (path.hasPrefix("/") ? URL(fileURLWithPath: path) : base.appendingPathComponent(path))
            .standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            throw SetupError("The profile needs “\(path)” for \(directive), but that file isn’t next to it.")
        }
        if let root, !isInside(source, root) {
            throw SetupError("The profile refers to “\(path)”, which is outside the archive.")
        }
        var name = safeFileName(source.lastPathComponent)
        if let existing = usedNames[name], existing != source {
            var number = 2
            while usedNames["\(number)-\(name)"] != nil { number += 1 }
            name = "\(number)-\(name)"
        }
        if usedNames[name] == nil {
            usedNames[name] = source
            files.append((source, name))
        }
        output.append("\(directive) \(containerProfilePath)/\(name)" + (rest.isEmpty ? "" : " " + rest))
    }
    if let inlineBlock { throw SetupError("The profile’s <\(inlineBlock)> block is never closed.") }
    guard hasRemote else { throw SetupError("The profile has no remote server line.") }
    return ConvertedProfile(config: output.joined(separator: "\n"), files: files, needsCredentials: needsCredentials)
}

/// An `.ovpn` file, or the profiles found in an unpacked `.zip`.
final class ProfileSource {
    let profiles: [URL]
    /// The unpacked archive, when the source was a zip. Referenced files must stay inside it.
    let root: URL?
    let suggestedName: String

    init(url: URL) throws {
        let fileName = url.deletingPathExtension().lastPathComponent
        guard url.pathExtension.lowercased() == "zip" else {
            profiles = [url]
            root = nil
            suggestedName = ProfileStore.cleanName(fileName)
            return
        }

        let listing = try runCommand("/usr/bin/zipinfo", ["-t", url.path], timeout: 15)
        guard listing.status == 0,
              let summary = listing.output.split(whereSeparator: \.isNewline).last,
              let entries = Int(summary.split(separator: " ").first ?? ""),
              let range = summary.range(of: #"(\d+) bytes uncompressed"#, options: .regularExpression),
              let size = Int64(summary[range].split(separator: " ").first ?? "") else {
            throw SetupError("The zip file can’t be read.")
        }
        guard entries <= maxArchiveEntries, size <= maxArchiveSize else {
            throw SetupError("The zip file is too large to be an OpenVPN profile.")
        }

        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("SiteHop-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        root = destination
        let unpack = try runCommand("/usr/bin/ditto", ["-x", "-k", url.path, destination.path], timeout: 30)
        guard unpack.status == 0 else {
            try? FileManager.default.removeItem(at: destination)
            throw SetupError("The zip file can’t be unpacked.")
        }

        var found: [URL] = []
        let enumerator = FileManager.default.enumerator(at: destination, includingPropertiesForKeys: [.isRegularFileKey],
                                                        options: [.skipsHiddenFiles])
        while let item = enumerator?.nextObject() as? URL {
            if item.lastPathComponent == "__MACOSX" { enumerator?.skipDescendants(); continue }
            let regular = (try? item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            if regular, ["ovpn", "conf"].contains(item.pathExtension.lowercased()), isInside(item, destination) {
                found.append(item)
            }
        }
        // A zip with .ovpn files may also carry unrelated .conf files; prefer the .ovpn ones.
        let ovpn = found.filter { $0.pathExtension.lowercased() == "ovpn" }
        profiles = (ovpn.isEmpty ? found : ovpn).sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        guard !profiles.isEmpty else {
            try? FileManager.default.removeItem(at: destination)
            throw SetupError("The zip file has no .ovpn profile.")
        }
        suggestedName = ProfileStore.cleanName(fileName)
    }

    /// A short label for a profile inside the source, relative to the archive.
    func label(for profile: URL) -> String {
        guard let root else { return profile.lastPathComponent }
        let rootPath = root.resolvingSymlinksInPath().path
        return String(profile.resolvingSymlinksInPath().path.dropFirst(rootPath.count + 1))
    }

    func suggestedName(for profile: URL) -> String {
        profiles.count == 1 ? suggestedName : ProfileStore.cleanName(profile.deletingPathExtension().lastPathComponent)
    }

    /// Removes the unpacked archive. Safe to call more than once.
    func cleanup() {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    deinit { cleanup() }
}

enum ProfileStore {
    static var dataDirectory: URL {
        if let path = ProcessInfo.processInfo.environment["SITEHOP_DATA_DIR"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SiteHop", isDirectory: true)
    }
    static var profilesDirectory: URL { dataDirectory.appendingPathComponent("profiles", isDirectory: true) }
    static func directory(for name: String) -> URL { profilesDirectory.appendingPathComponent(name, isDirectory: true) }
    static func configDirectory(for name: String) -> URL { directory(for: name).appendingPathComponent("openvpn", isDirectory: true) }

    /// Marks a profile's credential files as excluded from backups: the `openvpn` folder (the
    /// certificates, keys and configs; files written there later inherit the exclusion) and the
    /// username and password files. `settings.json` and the other files stay in backups.
    /// A failure is reported on stderr and never stops the caller.
    static func excludeCredentialsFromBackup(in folder: URL) {
        let targets = [folder.appendingPathComponent("openvpn", isDirectory: true),
                       folder.appendingPathComponent("openvpn_user"), folder.appendingPathComponent("openvpn_password")]
        for var url in targets where FileManager.default.fileExists(atPath: url.path) {
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            do { try url.setResourceValues(values) } catch {
                FileHandle.standardError.write(Data("SiteHop couldn’t exclude \(url.path) from backups: \(error.localizedDescription)\n".utf8))
            }
        }
    }

    private static let coveredLock = NSLock()
    /// Read and changed only while holding coveredLock: names() runs on the main thread and on background queues.
    nonisolated(unsafe) private static var coveredExistingProfiles = false

    /// One pass per launch over profiles imported by an earlier version.
    private static func excludeExistingCredentialsOnce(_ items: [String]) {
        coveredLock.lock()
        let covered = coveredExistingProfiles
        coveredExistingProfiles = true
        coveredLock.unlock()
        guard !covered else { return }
        for item in items where !item.hasPrefix(".") { excludeCredentialsFromBackup(in: directory(for: item)) }
    }

    static func names() -> [String] {
        let manager = FileManager.default
        guard let items = try? manager.contentsOfDirectory(atPath: profilesDirectory.path) else { return [] }
        excludeExistingCredentialsOnce(items)
        return items
            .filter { !$0.hasPrefix(".") && manager.fileExists(atPath: configDirectory(for: $0).appendingPathComponent(sourceConfigName).path) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static var selected: String? {
        get {
            let all = names()
            if let name = UserDefaults.standard.string(forKey: selectedProfileKey), all.contains(name) { return name }
            return all.first
        }
        set { UserDefaults.standard.set(newValue, forKey: selectedProfileKey) }
    }

    /// Deletes an imported profile: removes its tunnel project when the engine answers (best effort; the engine is
    /// never started for this), then its folder with the credentials, domains and server list. Held under the
    /// profile's tunnel lock so no other process starts its tunnel meanwhile. Blocking.
    /// Returns a warning when the tunnel couldn't be removed; throws, leaving the profile, when the folder can't be.
    static func delete(_ name: String) throws -> String? {
        guard names().contains(name) else { throw SetupError("There is no profile “\(name)”.") }
        return try TunnelLock.hold(name) {
            var warning: String?
            if dockerEngineAnswers() {
                do { try removeTunnelProject(composeProject(name)) } catch { warning = error.localizedDescription }
            }
            // Renamed to a hidden name first: the profile is gone from the list at once, and a failure while removing
            // the files can't leave a half-deleted profile in it.
            let manager = FileManager.default
            let doomed = profilesDirectory.appendingPathComponent(".deleting-\(UUID().uuidString)", isDirectory: true)
            let port = Settings.load(name).port
            do {
                try manager.moveItem(at: directory(for: name), to: doomed)
                // A later VPN can get this port, and the events before this one aren't its own.
                EventLog.record(Event(kind: .vpnRemoved, port: port))
            } catch {
                throw SetupError("The folder of “\(name)” couldn’t be removed: \(error.localizedDescription)")
            }
            do {
                try manager.removeItem(at: doomed)
            } catch {
                throw SetupError("“\(name)” is deleted, but some of its files remain in \(doomed.path): \(error.localizedDescription)")
            }
            return warning
        }
    }

    /// Renames a profile: removes its tunnel project, named after the profile, when the engine answers, then moves its
    /// folder. The domains, port, credentials and server list stay. Stop its tunnel first. Blocking.
    /// Returns a warning when the old tunnel couldn't be removed.
    static func rename(_ name: String, to newName: String) throws -> String? {
        guard names().contains(name) else { throw SetupError("There is no VPN “\(name)”.") }
        guard newName != name else { return nil }
        guard !names().contains(where: { $0.caseInsensitiveCompare(newName) == .orderedSame && $0 != name }) else {
            throw SetupError("A VPN named “\(newName)” exists already.")
        }
        return try TunnelLock.hold(name) {
            var warning: String?
            if dockerEngineAnswers() {
                do { try removeTunnelProject(composeProject(name)) } catch { warning = error.localizedDescription }
            }
            do {
                try FileManager.default.moveItem(at: directory(for: name), to: directory(for: newName))
            } catch {
                throw SetupError("“\(name)” couldn’t be renamed: \(error.localizedDescription)")
            }
            if UserDefaults.standard.string(forKey: selectedProfileKey) == name { selected = newName }
            return warning
        }
    }

    /// `name`, or the first of “name 2”, “name 3”… that no VPN has, ignoring letter case.
    static func freeName(_ name: String) -> String {
        let taken = Set(names().map { $0.lowercased() })
        guard taken.contains(name.lowercased()) else { return name }
        var number = 2
        while true {
            let suffix = " \(number)"
            let candidate = cleanName(String(name.prefix(60 - suffix.count)) + suffix)
            if !taken.contains(candidate.lowercased()) { return candidate }
            number += 1
        }
    }

    static func cleanName(_ text: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " ._-"))
        var name = String(text.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" })
            .trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }
        name = String(name.prefix(60)).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Profile" : name
    }

    static func writePrivate(_ data: Data, to url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw SetupError("SiteHop couldn’t write \(url.lastPathComponent).")
        }
    }

    private static func checkCredentials(user: String, password: String, needed: Bool) throws {
        for value in [user, password] where value.contains(where: { $0 == "\n" || $0 == "\r" || $0 == "\0" }) {
            throw SetupError("The username and password can’t contain line breaks.")
        }
        if needed && (user.isEmpty || password.isEmpty) {
            throw SetupError("This profile needs a username and password.")
        }
    }

    /// The username saved for a profile; empty when it has none.
    static func user(of name: String) -> String {
        let file = directory(for: name).appendingPathComponent("openvpn_user")
        return ((try? String(contentsOf: file, encoding: .utf8)) ?? "").trimmingCharacters(in: .newlines)
    }

    /// Whether the profile's OpenVPN config asks for a username and password.
    static func needsCredentials(_ name: String) -> Bool {
        let file = configDirectory(for: name).appendingPathComponent(sourceConfigName)
        return ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(whereSeparator: \.isNewline)
            .contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == "auth-user-pass" }
    }

    /// Changes a profile's username and password. The files are rewritten in place, not replaced: Docker Desktop's file
    /// sharing can keep serving a replaced file's or folder's old entry. Stop its tunnel first. Blocking.
    static func setCredentials(_ name: String, user: String, password: String) throws {
        guard names().contains(name) else { throw SetupError("There is no VPN “\(name)”.") }
        try checkCredentials(user: user, password: password, needed: needsCredentials(name))
        try TunnelLock.hold(name) {
            for (file, value) in [("openvpn_user", user), ("openvpn_password", password)] {
                let url = directory(for: name).appendingPathComponent(file)
                let data = Data((value.isEmpty ? "" : value + "\n").utf8)
                guard FileManager.default.fileExists(atPath: url.path) else { try writePrivate(data, to: url); continue }
                do {
                    let handle = try FileHandle(forWritingTo: url)
                    defer { try? handle.close() }
                    try handle.truncate(atOffset: 0)
                    try handle.write(contentsOf: data)
                } catch {
                    throw SetupError("SiteHop couldn’t write \(file).")
                }
            }
        }
        Pool.forgetExtraConnection(name)
    }

    /// Saves a converted profile and its credentials, replacing a profile of the same name.
    static func save(_ profile: ConvertedProfile, as name: String, user: String, password: String) throws {
        guard name == cleanName(name) else { throw SetupError("Choose a profile name with letters, numbers, spaces, dots or dashes.") }
        try checkCredentials(user: user, password: password, needed: profile.needsCredentials)

        let manager = FileManager.default
        for folder in [dataDirectory, profilesDirectory] {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        }
        let staging = profilesDirectory.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
        let config = staging.appendingPathComponent("openvpn", isDirectory: true)
        do {
            try manager.createDirectory(at: config, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try writePrivate(Data((profile.config + "\n").utf8), to: config.appendingPathComponent(sourceConfigName))
            for file in profile.files {
                let data = try Data(contentsOf: file.source)
                guard data.count <= maxProfileFileSize else { throw SetupError("\(file.source.lastPathComponent) is larger than 1 MB.") }
                try writePrivate(data, to: config.appendingPathComponent(file.name))
            }
            try writePrivate(Data((user.isEmpty ? "" : user + "\n").utf8), to: staging.appendingPathComponent("openvpn_user"))
            try writePrivate(Data((password.isEmpty ? "" : password + "\n").utf8), to: staging.appendingPathComponent("openvpn_password"))

            excludeCredentialsFromBackup(in: staging)

            let destination = directory(for: name)
            // A replaced profile keeps its domain list and port.
            let settings = destination.appendingPathComponent("settings.json")
            if manager.fileExists(atPath: settings.path) {
                try manager.copyItem(at: settings, to: staging.appendingPathComponent("settings.json"))
            }
            if manager.fileExists(atPath: destination.path) {
                // The server list and the files Storage moved aside live in the folder too; the swap would delete them.
                let servers = destination.appendingPathComponent("servers.json")
                if manager.fileExists(atPath: servers.path) {
                    try manager.copyItem(at: servers, to: staging.appendingPathComponent("servers.json"))
                }
                for name in try manager.contentsOfDirectory(atPath: destination.path) where name.contains(".unreadable-") {
                    try manager.copyItem(at: destination.appendingPathComponent(name), to: staging.appendingPathComponent(name))
                }
                _ = try manager.replaceItemAt(destination, withItemAt: staging)
            } else {
                try manager.moveItem(at: staging, to: destination)
            }
        } catch {
            try? manager.removeItem(at: staging)
            throw error
        }
        Pool.forgetExtraConnection(name)
    }
}
