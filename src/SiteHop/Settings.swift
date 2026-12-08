import Foundation

let selectedProfileKey = "SelectedProfile"

/// A profile's own domain list and the local port of its tunnel. An empty list turns the profile off.
struct ProfileSettings: Codable, Equatable {
    var domains: [String] = []
    var port: Int = firstProxyPort
}

enum Settings {
    static func url(_ profile: String) -> URL { ProfileStore.directory(for: profile).appendingPathComponent("settings.json") }

    private static func read(_ profile: String) -> ProfileSettings? {
        guard let data = try? Data(contentsOf: url(profile)) else { return nil }
        return try? JSONDecoder().decode(ProfileSettings.self, from: data)
    }

    static func load(_ profile: String) -> ProfileSettings {
        if let settings = read(profile) { return settings }
        ensure()
        return read(profile) ?? ProfileSettings()
    }

    static func save(_ settings: ProfileSettings, _ profile: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try? FileManager.default.removeItem(at: url(profile))
        try ProfileStore.writePrivate(data, to: url(profile))
    }

    /// Gives every profile without settings the lowest free port and an empty domain list, which is off.
    static func ensure() {
        let names = ProfileStore.names()
        var used = Set(names.compactMap(read).map(\.port))
        for name in names where read(name) == nil {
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
