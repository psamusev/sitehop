import Foundation
import CryptoKit

func isIPv4(_ text: String) -> Bool {
    var address = in_addr()
    return inet_pton(AF_INET, text, &address) == 1
}

func resolveIPv4(_ host: String) throws -> [String] {
    var hints = addrinfo()
    hints.ai_family = AF_INET
    hints.ai_socktype = SOCK_STREAM
    var list: UnsafeMutablePointer<addrinfo>?
    guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else {
        throw SetupError("The VPN server \(host) can’t be found. Check your internet connection.", .serverNotFound)
    }
    defer { freeaddrinfo(first) }
    var addresses: [String] = []
    var item: UnsafeMutablePointer<addrinfo>? = first
    while let current = item {
        if let raw = current.pointee.ai_addr, current.pointee.ai_family == AF_INET {
            var socketAddress = raw.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            if inet_ntop(AF_INET, &socketAddress.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil {
                let address = String(nulTerminated: buffer)
                if !addresses.contains(address) { addresses.append(address) }
            }
        }
        item = current.pointee.ai_next
    }
    guard !addresses.isEmpty else { throw SetupError("The VPN server \(host) has no IPv4 address.", .serverNotFound) }
    return addresses
}

// MARK: - Server pool

/// One domain's last result on one server.
struct DomainResult: Codable, Equatable {
    var ok: Bool
    var at: Date
    /// The status the site refused with, such as 403. Nil when it opened, or failed in another way.
    var refused: Int?
    /// True when every server tried is refused, so the refusal says nothing about this server and isn't a failure.
    var unclear: Bool?

    var isUnclear: Bool { unclear == true }
    var isFailure: Bool { !ok && !isUnclear }
}

/// How long a stored result counts as recent: **Test All Servers** skips domains with a result younger than this.
let recentResultLifetime: TimeInterval = 24 * 3600
/// How many servers a switch tries, best first. Test All Servers tries every one.
let serversTriedPerSwitch = 5

/// One VPN server behind a profile's `remote` host name, with the user's tick and the last test results.
struct PoolServer: Codable, Equatable {
    var host: String
    var address: String
    var enabled = true
    /// False while the provider's DNS doesn't list this address. Providers rotate which servers they list,
    /// so it stays usable: it is dropped when the tunnel fails to start on it, or after `unlistedLifetime`.
    var inDNS = true
    /// When DNS last listed this address.
    var lastSeen: Date?
    /// When this server was last tested, for any domain.
    var checkedAt: Date?
    /// The last result for each domain, by domain name.
    var results: [String: DomainResult] = [:]
    /// Set when the tunnel didn't start on this server.
    var error: String?
    /// True when `results` came from a file with one result for a whole list. Not stored.
    private(set) var migrated = false

    init(host: String, address: String) {
        self.host = host
        self.address = address
    }

    private enum CodingKeys: String, CodingKey {
        case host, address, enabled, inDNS, lastSeen, checkedAt, results, error
        // Written by versions that kept one result for the whole list; read, never written.
        case checkedDomains, failedDomains
    }

    /// Only the host and address are needed; every other key falls back to its default, and unknown keys are ignored.
    /// A file from before per-domain results has one result for a whole list: each of its domains gets that
    /// result, dated when the list was checked.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        host = try container.decode(String.self, forKey: .host)
        address = try container.decode(String.self, forKey: .address)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        inDNS = try container.decodeIfPresent(Bool.self, forKey: .inDNS) ?? true
        lastSeen = try container.decodeIfPresent(Date.self, forKey: .lastSeen)
        checkedAt = try container.decodeIfPresent(Date.self, forKey: .checkedAt)
        error = try container.decodeIfPresent(String.self, forKey: .error)
        if let stored = try container.decodeIfPresent([String: DomainResult].self, forKey: .results) {
            results = stored
        } else if error == nil, let checked = try container.decodeIfPresent([String].self, forKey: .checkedDomains), let at = checkedAt {
            migrated = true
            let failed = Set(try container.decodeIfPresent([String].self, forKey: .failedDomains) ?? [])
            for domain in checked { results[domain] = DomainResult(ok: !failed.contains(domain), at: at) }
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(host, forKey: .host)
        try container.encode(address, forKey: .address)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(inDNS, forKey: .inDNS)
        try container.encodeIfPresent(lastSeen, forKey: .lastSeen)
        try container.encodeIfPresent(checkedAt, forKey: .checkedAt)
        if !results.isEmpty { try container.encode(results, forKey: .results) }
        try container.encodeIfPresent(error, forKey: .error)
    }

    /// Stores a check of `domains`, of which `failed` didn't load; `refused` has the status of those that refused.
    /// Results of other domains stay.
    mutating func record(domains: [String], failed: [String], refused: [String: Int] = [:], at date: Date = Date()) {
        checkedAt = date
        for domain in domains {
            results[domain] = DomainResult(ok: !failed.contains(domain), at: date, refused: refused[domain])
        }
        error = nil
    }

    /// Drops the results of domains that are no longer in the list.
    mutating func keepResults(for domains: [String]) {
        let wanted = Set(domains)
        results = results.filter { wanted.contains($0.key) }
        migrated = false
    }

    /// The domains of the list that failed on this server. Unclear ones didn't.
    func failed(in domains: [String]) -> [String] { domains.filter { results[$0]?.isFailure == true } }

    /// The domains of the list that answer with an error on every server tried.
    func unclear(in domains: [String]) -> [String] { domains.filter { results[$0]?.isUnclear == true } }

    /// The domains of the list with no result, or, with `recent`, none from the last `recentResultLifetime`. Never a zone.
    func unchecked(in domains: [String], recent: Bool = false, now: Date = Date()) -> [String] {
        withoutZones(domains).filter { domain in
            guard let result = results[domain] else { return true }
            return recent && now.timeIntervalSince(result.at) > recentResultLifetime
        }
    }

    /// The domains of the list that haven't loaded through this server in the last `recentResultLifetime`; all of them
    /// when its tunnel didn't start.
    func withoutRecentPass(in domains: [String], now: Date = Date()) -> [String] {
        guard error == nil else { return withoutZones(domains) }
        let stale = Set(unchecked(in: domains, recent: true, now: now))
        return withoutZones(domains).filter { stale.contains($0) || results[$0]?.isFailure == true }
    }

    /// Whether every domain of the list loaded through this server, unclear ones aside; false when the tunnel didn't start or any domain
    /// failed; nil when no domain failed but some haven't been tested on this server. Zones don't count. With nothing but
    /// zones, a server passes once its tunnel has started.
    func reachable(for domains: [String]) -> Bool? {
        if error != nil && checkedAt != nil { return false }
        if !failed(in: domains).isEmpty { return false }
        guard !withoutZones(domains).isEmpty else { return domains.isEmpty || checkedAt == nil ? nil : true }
        return unchecked(in: domains).isEmpty ? true : nil
    }
}

/// Whether the VPN provider lets a server test connect next to the VPN's own connection, and when that was seen.
struct ExtraConnection: Codable, Equatable {
    var works: Bool
    var at = Date()
}

/// How long a connection limit is remembered, in case the plan changes or another device had taken the last connection.
let connectionLimitLifetime: TimeInterval = 7 * 24 * 3600

struct ServerPool: Codable {
    var servers: [PoolServer] = []
    var current: String?
    /// Nil until a server test has shown it.
    var extraConnection: ExtraConnection?
    /// Nil until servers have been tested at once.
    var testsAtOnce: TestsAtOnce?

    /// Whether the VPN has to be paused while servers are tested.
    func testsNeedPause(now: Date = Date()) -> Bool {
        guard let extraConnection, !extraConnection.works else { return false }
        return now.timeIntervalSince(extraConnection.at) < connectionLimitLifetime
    }

    var currentServer: PoolServer? { servers.first { $0.address == current } }
    /// The place of the server in use in the list, from 1: what the event log and the diagnostics report call it.
    var currentNumber: Int? { number(of: current) }

    func number(of address: String?) -> Int? { servers.firstIndex { $0.address == address }.map { $0 + 1 } }

    /// Stores a check on the server at `index`. A site that is unclear already stays so when it refuses here too.
    mutating func record(at index: Int, domains: [String], failed: [String], refused: [String: Int], date: Date = Date()) {
        let unclear = refused.keys.filter { domain in servers.contains { $0.results[domain]?.isUnclear == true } }
        servers[index].record(domains: domains, failed: failed, refused: refused, at: date)
        for domain in unclear { servers[index].results[domain]?.unclear = true }
    }

    /// Stores that the tunnel didn't start on a server. One that DNS doesn't list either has most likely been retired,
    /// so it goes.
    mutating func recordNoConnection(_ address: String, _ reason: String?) {
        guard let index = servers.firstIndex(where: { $0.address == address }) else { return }
        servers[index].checkedAt = Date()
        servers[index].error = reason
        if !servers[index].inDNS { servers.remove(at: index) }
    }

    /// Marks the sites that refuse every server tried as unclear: switching can't help them, and no server is to blame.
    /// A site that opens on any server isn't unclear, because then the servers that it refuses are blocked.
    /// "Every server tried" is every ticked one, or as many as a switch covers. An unclear site stays so until a server
    /// opens it, so a new server in the list doesn't start the search again. Older failures without a status don't count as
    /// tried: SiteHop 1.0.0 stored refusals that way.
    mutating func settleUnclearSites(now: Date = Date()) {
        for domain in Set(servers.flatMap(\.results.keys)) {
            let says = { (result: DomainResult) in
                result.ok || result.refused != nil || now.timeIntervalSince(result.at) <= recentResultLifetime
            }
            let results = servers.compactMap { $0.results[domain] }.filter(says)
            let unclear: Bool
            if results.contains(where: \.ok) {
                unclear = false
            } else if results.contains(where: \.isUnclear) {
                unclear = true
            } else {
                let tried = { (server: PoolServer) in server.results[domain].map(says) == true || server.error != nil }
                let triedEnough = servers.filter(tried).count > serversTriedPerSwitch || servers.filter(\.enabled).allSatisfy(tried)
                unclear = triedEnough && !results.isEmpty && results.allSatisfy { $0.refused != nil }
            }
            for index in servers.indices where servers[index].results[domain]?.refused != nil {
                servers[index].results[domain]?.unclear = unclear ? true : nil
            }
        }
    }

    init() {}

    private enum CodingKeys: String, CodingKey { case version, servers, current, extraConnection, testsAtOnce }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        servers = try container.decodeIfPresent([PoolServer].self, forKey: .servers) ?? []
        current = try container.decodeIfPresent(String.self, forKey: .current)
        extraConnection = try container.decodeIfPresent(ExtraConnection.self, forKey: .extraConnection)
        testsAtOnce = try container.decodeIfPresent(TestsAtOnce.self, forKey: .testsAtOnce)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(storedFormatVersion, forKey: .version)
        try container.encode(servers, forKey: .servers)
        try container.encodeIfPresent(current, forKey: .current)
        try container.encodeIfPresent(extraConnection, forKey: .extraConnection)
        try container.encodeIfPresent(testsAtOnce, forKey: .testsAtOnce)
    }
}

/// How long a server the provider no longer lists stays in the list.
let unlistedLifetime: TimeInterval = 14 * 24 * 3600

enum Pool {
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    static func url(_ profile: String) -> URL { ProfileStore.directory(for: profile).appendingPathComponent("servers.json") }

    static func load(_ profile: String) -> ServerPool {
        guard case .value(var pool) = Storage.read(ServerPool.self, at: url(profile), profile: profile, decoder: decoder) else {
            return ServerPool()
        }
        // Results migrated from a whole-list result cover only the domains the profile has now.
        if pool.servers.contains(where: \.migrated) {
            let domains = Settings.load(profile).domains
            for index in pool.servers.indices where pool.servers[index].migrated { pool.servers[index].keepResults(for: domains) }
        }
        return pool
    }

    static func save(_ pool: ServerPool, _ profile: String) throws {
        let data = try encoder.encode(pool)
        try Storage.write(data, to: url(profile), profile: profile)
    }

    private static let updateLock = NSLock()

    /// Held across a read and the write that follows, so neither the app's threads nor another SiteHop process (the
    /// command line) overwrites the other's changes. Not recursive: `body` must not call `update`.
    private static func locked<T>(_ profile: String, _ body: () throws -> T) rethrows -> T {
        try updateLock.withLock {
            let file = ProfileStore.directory(for: profile).appendingPathComponent(".servers.lock")
            let descriptor = open(file.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
            if descriptor >= 0 { flock(descriptor, LOCK_EX) }
            // Closing it releases the flock.
            defer { if descriptor >= 0 { close(descriptor) } }
            return try body()
        }
    }

    static func update(_ profile: String, _ change: (inout ServerPool) -> Void) throws {
        try locked(profile) {
            var pool = load(profile)
            change(&pool)
            pool.settleUnclearSites()
            try save(pool, profile)
        }
    }

    /// Makes `address` the server in use, or the one `choose` picks when it is nil or gone. Nil when no server is ticked.
    static func use(_ address: String?, _ profile: String) throws -> PoolServer? {
        let domains = Settings.load(profile).domains
        return try locked(profile) {
            var pool = load(profile)
            guard let server = pool.servers.first(where: { $0.address == address }) ?? choose(pool, domains: domains) else { return nil }
            pool.current = server.address
            try save(pool, profile)
            return server
        }
    }

    /// Drops every server's results for domains that are no longer in the profile's list, so removing a domain needs no check.
    static func pruneResults(_ profile: String, keeping domains: [String]) {
        guard FileManager.default.fileExists(atPath: url(profile).path) else { return }
        try? update(profile) { pool in
            for index in pool.servers.indices { pool.servers[index].keepResults(for: domains) }
        }
    }

    /// Forgets how many connections the plan allows, because the profile or its login changed.
    static func forgetExtraConnection(_ profile: String) {
        let pool = load(profile)
        guard pool.extraConnection != nil || pool.testsAtOnce != nil else { return }
        try? update(profile) {
            $0.extraConnection = nil
            $0.testsAtOnce = nil
        }
    }

    /// The domains with no result on the server in use. All of them when no server has been tested.
    static func uncheckedDomains(_ profile: String, _ domains: [String]) -> [String] {
        guard !domains.isEmpty else { return [] }
        let pool = load(profile)
        guard let current = pool.servers.first(where: { $0.address == pool.current }) else { return withoutZones(domains) }
        return current.unchecked(in: domains)
    }

    /// Host names or addresses on the profile's `remote` lines, in order, outside inline blocks.
    static func remoteHosts(_ source: String) -> [String] {
        var hosts: [String] = []
        for words in directives(source) where words.count >= 2 && words[0].lowercased() == "remote" && !hosts.contains(words[1]) {
            hosts.append(words[1])
        }
        return hosts
    }

    /// The words of each line of an OpenVPN profile, outside inline blocks.
    static func directives(_ source: String) -> [[String]] {
        var lines: [[String]] = []
        var inlineBlock: String?
        for rawLine in source.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if let block = inlineBlock {
                if line.lowercased() == "</\(block)>" { inlineBlock = nil }
                continue
            }
            if line.hasPrefix("<"), line.hasSuffix(">"), !line.hasPrefix("</"), line.count > 2 {
                inlineBlock = String(line.dropFirst().dropLast()).lowercased()
                continue
            }
            if !line.isEmpty { lines.append(line.split(whereSeparator: \.isWhitespace).map(String.init)) }
        }
        return lines
    }

    /// Resolves the profile's host names again. New addresses are added ticked; addresses DNS no longer lists
    /// are marked but kept. When DNS fails, the stored list is used as it is.
    @discardableResult
    static func refresh(_ profile: String, resolve: (String) throws -> [String] = resolveIPv4) throws -> ServerPool {
        let source = try String(contentsOf: ProfileStore.configDirectory(for: profile).appendingPathComponent(sourceConfigName),
                                encoding: .utf8)
        // Looked up before the list is read, so results stored while DNS answers aren't lost.
        var resolved: [(host: String, addresses: [String])] = []
        var firstError: Error?
        for host in remoteHosts(source) {
            let addresses: [String]
            if isIPv4(host) {
                addresses = [host]
            } else {
                do { addresses = try resolve(host) } catch {
                    firstError = firstError ?? error
                    continue
                }
            }
            resolved.append((host, addresses))
        }
        return try locked(profile) { try refreshLocked(profile, resolved, firstError) }
    }

    private static func refreshLocked(_ profile: String, _ resolved: [(host: String, addresses: [String])], _ firstError: Error?) throws -> ServerPool {
        var pool = load(profile)
        let resolvedHosts = Set(resolved.map(\.host))
        var seen = Set<String>()
        for (host, addresses) in resolved {
            for address in addresses {
                seen.insert(host + " " + address)
                if let index = pool.servers.firstIndex(where: { $0.host == host && $0.address == address }) {
                    pool.servers[index].inDNS = true
                    pool.servers[index].lastSeen = Date()
                } else {
                    var server = PoolServer(host: host, address: address)
                    server.lastSeen = Date()
                    pool.servers.append(server)
                }
            }
        }
        for index in pool.servers.indices where resolvedHosts.contains(pool.servers[index].host)
            && !seen.contains(pool.servers[index].host + " " + pool.servers[index].address) {
            pool.servers[index].inDNS = false
            if pool.servers[index].lastSeen == nil { pool.servers[index].lastSeen = Date() }
        }
        let cutoff = Date().addingTimeInterval(-unlistedLifetime)
        pool.servers.removeAll { !$0.inDNS && ($0.lastSeen ?? Date()) < cutoff }
        if pool.servers.isEmpty { throw firstError ?? SetupError("The profile has no remote server line.") }
        try save(pool, profile)
        return pool
    }

    /// Lower is better: servers that passed, then untested ones, then ones that failed; listed in DNS first.
    static func rank(_ server: PoolServer, _ domains: [String]) -> Int {
        let result: Int
        switch server.reachable(for: domains) {
        case true?: result = 0
        case nil: result = 1
        case false?: result = 2
        }
        // Among servers with the same outcome, fewer known failures for these domains come first.
        return result * 10 + min(server.failed(in: domains).count, 9) + (server.inDNS ? 0 : 100)
    }

    /// The current server while it is ticked and hasn't failed; otherwise the best ticked server.
    static func choose(_ pool: ServerPool, domains: [String]) -> PoolServer? {
        let ticked = pool.servers.filter(\.enabled)
        if let current = ticked.first(where: { $0.address == pool.current }), server(current, isUsableFor: domains) {
            return current
        }
        return ticked.enumerated().min { (rank($0.element, domains), $0.offset) < (rank($1.element, domains), $1.offset) }?.element
    }

    private static func server(_ server: PoolServer, isUsableFor domains: [String]) -> Bool {
        server.reachable(for: domains) != false
    }

    /// Ticked servers to try after `current` failed, best first.
    static func alternatives(_ pool: ServerPool, domains: [String]) -> [PoolServer] {
        pool.servers.enumerated()
            .filter { $0.element.enabled && $0.element.address != pool.current }
            .sorted { (rank($0.element, domains), $0.offset) < (rank($1.element, domains), $1.offset) }
            .map(\.element)
    }
}

/// Gluetun's custom provider accepts only an IP address on `remote`, and connects to one server.
/// The `remote` line for the chosen server's host gets its address; other `remote` lines are left out.
func renderRuntimeConfig(_ source: String, server: PoolServer) -> String {
    var inlineBlock: String?
    var placed = false
    return source.components(separatedBy: "\n").compactMap { rawLine -> String? in
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        if let block = inlineBlock {
            if line.lowercased() == "</\(block)>" { inlineBlock = nil }
            return rawLine
        }
        if line.hasPrefix("<"), line.hasSuffix(">"), !line.hasPrefix("</"), line.count > 2 {
            inlineBlock = String(line.dropFirst().dropLast()).lowercased()
            return rawLine
        }
        let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count >= 2, tokens[0].lowercased() == "remote" else { return rawLine }
        guard !placed, tokens[1] == server.host else { return nil }
        placed = true
        return (["remote", server.address] + tokens.dropFirst(2)).joined(separator: " ")
    }.joined(separator: "\n")
}

func configFingerprint(_ config: String) -> String {
    SHA256.hash(data: Data(config.utf8)).map { String(format: "%02x", $0) }.joined()
}

/// Writes profile.conf for the chosen server (or `address`) and returns its fingerprint.
/// The fingerprint labels the container, so Compose recreates it exactly when the running one has a different config:
/// Gluetun reads its profile only at start, and Compose doesn't see changes inside a mounted folder.
@discardableResult
func writeRuntimeConfig(profile: String, address: String? = nil) throws -> (fingerprint: String, server: PoolServer) {
    let folder = ProfileStore.configDirectory(for: profile)
    let source = try storedConfig(profile)
    try Pool.refresh(profile)
    guard let server = try Pool.use(address, profile) else {
        throw SetupError("No server is ticked for “\(profile)”. Tick at least one in Settings → Advanced.", .noServerTicked)
    }

    let rendered = renderRuntimeConfig(source, server: server)
    let target = folder.appendingPathComponent(profileConfigName)
    if (try? String(contentsOf: target, encoding: .utf8)) != rendered {
        try? FileManager.default.removeItem(at: target)
        try ProfileStore.writePrivate(Data(rendered.utf8), to: target)
    }
    return (configFingerprint(rendered), server)
}
