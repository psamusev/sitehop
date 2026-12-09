import Foundation

let selectedProfileKey = "SelectedProfile"

/// A profile's own domain list and the local port of its tunnel. An empty list turns the profile off.
/// Every key is optional on reading, so a file from an older version gets defaults and a newer one's extra keys are ignored.
struct ProfileSettings: Codable, Equatable {
    var domains: [String] = []
    var port: Int = firstProxyPort

    init(domains: [String] = [], port: Int = firstProxyPort) {
        self.domains = domains
        self.port = port
    }

    private enum CodingKeys: String, CodingKey { case version, domains, port }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        domains = try container.decodeIfPresent([String].self, forKey: .domains) ?? []
        port = try container.decodeIfPresent(Int.self, forKey: .port) ?? firstProxyPort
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
        case .value(let settings): return settings
        case .tooNew: return ProfileSettings()
        case .missing:
            ensure()
            if case .value(let settings) = read(profile) { return settings }
            return ProfileSettings()
        }
    }

    static func save(_ settings: ProfileSettings, _ profile: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try Storage.write(data, to: url(profile), profile: profile)
    }

    /// Gives every profile without settings the lowest free port and an empty domain list, which is off.
    static func ensure() {
        let names = ProfileStore.names()
        var used = Set<Int>()
        var missing: [String] = []
        for name in names {
            switch read(name) {
            case .value(let settings): used.insert(settings.port)
            case .missing: missing.append(name)
            case .tooNew: break
            }
        }
        for name in missing {
            var settings = ProfileSettings()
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
