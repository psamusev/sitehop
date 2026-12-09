import Foundation

let selectedProfileKey = "SelectedProfile"

/// A profile's own domain list and the local port of its tunnel. An empty list turns the profile off.
/// Every key is optional on reading, so a file from an older version gets defaults and a newer one's extra keys are ignored.
struct ProfileSettings: Codable, Equatable {
    var domains: [String] = []
    var port: Int = firstProxyPort
    /// False when the file had no `port`, so `Settings` gives it the lowest free one. Not stored.
    private(set) var hasPort = true

    init(domains: [String] = [], port: Int = firstProxyPort) {
        self.domains = domains
        self.port = port
    }

    private enum CodingKeys: String, CodingKey { case version, domains, port }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        domains = try container.decodeIfPresent([String].self, forKey: .domains) ?? []
        if let stored = try container.decodeIfPresent(Int.self, forKey: .port) {
            port = stored
        } else {
            port = firstProxyPort
            hasPort = false
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(storedFormatVersion, forKey: .version)
        try container.encode(domains, forKey: .domains)
        try container.encode(port, forKey: .port)
    }
}

enum Settings {
    static func url(_ profile: String) -> URL { ProfileStore.directory(for: profile).appendingPathComponent("settings.json") }

    private static func read(_ profile: String) -> StoredFile<ProfileSettings> {
        Storage.read(ProfileSettings.self, at: url(profile), profile: profile)
    }

    static func load(_ profile: String) -> ProfileSettings {
        switch read(profile) {
        case .value(let settings) where settings.hasPort: return settings
        case .value, .missing:
            ensure()
            if case .value(let settings) = read(profile) { return settings }
            return ProfileSettings()
        case .tooNew(_, let port): return ProfileSettings(domains: [], port: port ?? firstProxyPort)
        case .unreadable: return ProfileSettings()
        }
    }

    /// Why the profile's settings can't be used or changed (a newer SiteHop's file, or one that can't be read), if so.
    static func blocker(_ profile: String) -> String? {
        switch read(profile) {
        case .tooNew(let version, _): return Storage.tooNewMessage("settings.json", profile, version)
        case .unreadable(let reason): return Storage.unreadableMessage("settings.json", profile, reason)
        case .value, .missing: return nil
        }
    }

    /// Whether the profile's tunnel must be kept: it has domains, or its settings can't be read, so nobody knows.
    static func keepsTunnel(_ profile: String) -> Bool {
        blocker(profile) != nil || !load(profile).domains.isEmpty
    }

    static func save(_ settings: ProfileSettings, _ profile: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try Storage.write(data, to: url(profile), profile: profile)
    }

    /// Gives every profile without settings, or without a port, the lowest free port; a profile without settings gets an
    /// empty domain list, which is off. Ports of files that can't be used (newer version) stay reserved when known.
    /// Ports of profiles deleted while a launched browser still routes to them; not given to a new profile until the
    /// next launch, so that browser's old rules never reach another profile's tunnel. Main thread only.
    nonisolated(unsafe) static var reservedPorts = Set<Int>()

    static func ensure() {
        let names = ProfileStore.names()
        var used = reservedPorts
        var missing: [(name: String, settings: ProfileSettings)] = []
        for name in names {
            switch read(name) {
            case .value(let settings):
                if settings.hasPort { used.insert(settings.port) } else { missing.append((name, settings)) }
            case .missing: missing.append((name, ProfileSettings()))
            case .tooNew(_, let port): if let port { used.insert(port) }
            case .unreadable: break
            }
        }
        for (name, var settings) in missing {
            settings.port = firstProxyPort
            while used.contains(settings.port) { settings.port += 1 }
            used.insert(settings.port)
            try? save(settings, name)
        }
    }

    /// Every profile with its settings, in profile order.
    static func all() -> [(name: String, settings: ProfileSettings)] {
        ensure()
        return ProfileStore.names().map { ($0, load($0)) }
    }

    /// Profiles that have domains, so they run a tunnel.
    static func active() -> [(name: String, settings: ProfileSettings)] {
        all().filter { !$0.settings.domains.isEmpty }
    }
}
