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
        throw SetupError("The VPN server \(host) can’t be found. Check your internet connection.")
    }
    defer { freeaddrinfo(first) }
    var addresses: [String] = []
    var item: UnsafeMutablePointer<addrinfo>? = first
    while let current = item {
        if let raw = current.pointee.ai_addr, current.pointee.ai_family == AF_INET {
            var socketAddress = raw.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            if inet_ntop(AF_INET, &socketAddress.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil {
                let address = String(cString: buffer)
                if !addresses.contains(address) { addresses.append(address) }
            }
        }
        item = current.pointee.ai_next
    }
    guard !addresses.isEmpty else { throw SetupError("The VPN server \(host) has no IPv4 address.") }
    return addresses
}

// MARK: - Server pool

/// One VPN server behind a profile's `remote` host name, with the user's tick and the last test result.
struct PoolServer: Codable, Equatable {
    var host: String
    var address: String
    var enabled = true
    /// False while the provider's DNS doesn't list this address. Providers rotate which servers they list,
    /// so it stays usable: it is dropped when the tunnel fails to start on it, or after `unlistedLifetime`.
    var inDNS = true
    /// When DNS last listed this address.
    var lastSeen: Date?
    var checkedAt: Date?
    var checkedDomains: [String] = []
    var failedDomains: [String] = []
    /// Set when the tunnel didn't start on this server.
    var error: String?

    init(host: String, address: String) {
        self.host = host
        self.address = address
    }

    /// Only the host and address are needed; every other key falls back to its default, and unknown keys are ignored.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        host = try container.decode(String.self, forKey: .host)
        address = try container.decode(String.self, forKey: .address)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        inDNS = try container.decodeIfPresent(Bool.self, forKey: .inDNS) ?? true
        lastSeen = try container.decodeIfPresent(Date.self, forKey: .lastSeen)
        checkedAt = try container.decodeIfPresent(Date.self, forKey: .checkedAt)
        checkedDomains = try container.decodeIfPresent([String].self, forKey: .checkedDomains) ?? []
        failedDomains = try container.decodeIfPresent([String].self, forKey: .failedDomains) ?? []
        error = try container.decodeIfPresent(String.self, forKey: .error)
    }

    /// Whether every domain loaded through this server, or nil when it wasn't tested with this list.
    func reachable(for domains: [String]) -> Bool? {
        guard checkedAt != nil, checkedDomains == domains else { return nil }
        return error == nil && failedDomains.isEmpty
    }
}

struct ServerPool: Codable {
    var servers: [PoolServer] = []
    var current: String?

    init() {}

    private enum CodingKeys: String, CodingKey { case version, servers, current }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        servers = try container.decodeIfPresent([PoolServer].self, forKey: .servers) ?? []
        current = try container.decodeIfPresent(String.self, forKey: .current)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(storedFormatVersion, forKey: .version)
        try container.encode(servers, forKey: .servers)
        try container.encodeIfPresent(current, forKey: .current)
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
        if case .value(let pool) = Storage.read(ServerPool.self, at: url(profile), profile: profile, decoder: decoder) { return pool }
        return ServerPool()
    }

    static func save(_ pool: ServerPool, _ profile: String) throws {
        let data = try encoder.encode(pool)
        try Storage.write(data, to: url(profile), profile: profile)
    }

    static func update(_ profile: String, _ change: (inout ServerPool) -> Void) throws {
        var pool = load(profile)
        change(&pool)
        try save(pool, profile)
    }

    /// Host names or addresses on the profile's `remote` lines, in order, outside inline blocks.
    static func remoteHosts(_ source: String) -> [String] {
        var hosts: [String] = []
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
            let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
            if tokens.count >= 2, tokens[0].lowercased() == "remote", !hosts.contains(tokens[1]) { hosts.append(tokens[1]) }
        }
        return hosts
    }

    /// Resolves the profile's host names again. New addresses are added ticked; addresses DNS no longer lists
    /// are marked but kept. When DNS fails, the stored list is used as it is.
    @discardableResult
    static func refresh(_ profile: String, resolve: (String) throws -> [String] = resolveIPv4) throws -> ServerPool {
        let source = try String(contentsOf: ProfileStore.configDirectory(for: profile).appendingPathComponent(sourceConfigName),
                                encoding: .utf8)
        var pool = load(profile)
        var resolvedHosts = Set<String>()
        var seen = Set<String>()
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
            resolvedHosts.insert(host)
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
        return result + (server.inDNS ? 0 : 3)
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

/// Writes profile.conf for the chosen server (or `address`) and returns its fingerprint.
/// The fingerprint labels the container, so Compose recreates it exactly when the running one has a different config:
/// Gluetun reads its profile only at start, and Compose doesn't see changes inside a mounted folder.
@discardableResult
func writeRuntimeConfig(profile: String, address: String? = nil) throws -> (fingerprint: String, server: PoolServer) {
    let folder = ProfileStore.configDirectory(for: profile)
    let source = try String(contentsOf: folder.appendingPathComponent(sourceConfigName), encoding: .utf8)
    var pool = try Pool.refresh(profile)
    let picked = address.flatMap { address in pool.servers.first { $0.address == address } }
        ?? Pool.choose(pool, domains: Settings.load(profile).domains)
    guard let server = picked else {
        throw SetupError("No server is ticked for “\(profile)”. Tick at least one in Servers….")
    }
    pool.current = server.address
    try Pool.save(pool, profile)

    let rendered = renderRuntimeConfig(source, server: server)
    let fingerprint = SHA256.hash(data: Data(rendered.utf8)).map { String(format: "%02x", $0) }.joined()
    let target = folder.appendingPathComponent(profileConfigName)
    if (try? String(contentsOf: target, encoding: .utf8)) != rendered {
        try? FileManager.default.removeItem(at: target)
        try ProfileStore.writePrivate(Data(rendered.utf8), to: target)
    }
    return (fingerprint, server)
}
