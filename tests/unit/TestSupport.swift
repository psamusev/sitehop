import Foundation
@testable import SiteHop

/// A server at a documentation address, with results already stored: `passed`, `failed` and `refused` (403) are domains
/// tested on it.
func makeServer(_ last: Int, enabled: Bool = true, inDNS: Bool = true, passed: [String] = [], failed: [String] = [],
                refused: [String] = [], error: String? = nil, at date: Date = Date()) -> PoolServer {
    var server = PoolServer(host: "vpn.example", address: "203.0.113.\(last)")
    server.enabled = enabled
    server.inDNS = inDNS
    if !passed.isEmpty || !failed.isEmpty || !refused.isEmpty {
        server.record(domains: passed + failed + refused, failed: failed + refused,
                      refused: Dictionary(uniqueKeysWithValues: refused.map { ($0, 403) }), at: date)
    }
    if let error {
        server.error = error
        server.checkedAt = date
    }
    return server
}

func makePool(_ servers: [PoolServer], current: Int? = nil) -> ServerPool {
    var pool = ServerPool()
    pool.servers = servers
    pool.current = current.map { "203.0.113.\($0)" }
    return pool
}

func addresses(_ servers: [PoolServer]) -> [String] { servers.map(\.address) }
