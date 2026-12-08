import Foundation

/// The port the first profile's proxy listens on; later profiles take the next free ones.
let firstProxyPort = 8888

struct SetupError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Parses one domain per line. An empty list is allowed only with `allowEmpty`: it turns a profile off.
func parseDomains(_ text: String, allowEmpty: Bool = false) throws -> [String] {
    var seen = Set<String>()
    var domains: [String] = []
    let labelPattern = /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/

    for (index, line) in text.components(separatedBy: .newlines).enumerated() {
        var domain = line.trimmingCharacters(in: .whitespaces).lowercased()
        if domain.hasSuffix(".") { domain.removeLast() }
        if domain.isEmpty { continue }
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard domain.utf8.count <= 253,
              labels.count >= 2,
              labels.allSatisfy({ $0.wholeMatch(of: labelPattern) != nil }),
              labels.last?.contains(where: { $0.isASCII && $0.isLetter }) == true else {
            throw SetupError("Line \(index + 1) needs a domain such as example.com.")
        }
        if seen.insert(domain).inserted { domains.append(domain) }
    }
    guard allowEmpty || !domains.isEmpty else { throw SetupError("Enter at least one domain.") }
    guard domains.count <= 200 else { throw SetupError("Enter up to 200 domains.") }
    return domains
}

/// One rule of the PAC: a domain, with its subdomains, goes to the proxy on `port`.
struct Route: Equatable {
    let domain: String
    let port: Int
}

/// Routes for every profile that has domains, in profile order. A domain listed by more than one profile goes to
/// the first of them, so each domain has one route. More specific domains win in the PAC (see makePAC).
func routes(_ profiles: [(name: String, settings: ProfileSettings)]) -> [Route] {
    var seen = Set<String>()
    var result: [Route] = []
    for profile in profiles {
        for domain in profile.settings.domains where seen.insert(domain).inserted {
            result.append(Route(domain: domain, port: profile.settings.port))
        }
    }
    return result
}

/// Domains that more than one profile lists, with those profiles in order. The first one carries the domain.
func overlaps(_ profiles: [(name: String, settings: ProfileSettings)]) -> [(domain: String, profiles: [String])] {
    var owners: [String: [String]] = [:]
    var order: [String] = []
    for profile in profiles {
        for domain in profile.settings.domains {
            if owners[domain] == nil { order.append(domain) }
            owners[domain, default: []].append(profile.name)
        }
    }
    return order.compactMap { owners[$0]!.count > 1 ? ($0, owners[$0]!) : nil }
}

func makePAC(_ domains: [String]) throws -> String {
    try makePAC(routes: domains.map { Route(domain: $0, port: firstProxyPort) })
}

/// The longest matching domain decides, so `video.example.com` in one profile beats `example.com` in another.
func makePAC(routes: [Route]) throws -> String {
    let sorted = routes.enumerated()
        .sorted { ($0.element.domain.count, -$0.offset) > ($1.element.domain.count, -$1.offset) }
        .map { [$0.element.domain, "PROXY 127.0.0.1:\($0.element.port)"] }
    let json = String(decoding: try JSONSerialization.data(withJSONObject: sorted), as: UTF8.self)
    return """
    function FindProxyForURL(url, host) {
      host = host.toLowerCase().replace(/\\.$/, "");
      var rules = \(json);
      for (var index = 0; index < rules.length; index++) {
        var domain = rules[index][0];
        var suffix = "." + domain;
        if (host === domain ||
            (host.length > suffix.length && host.slice(-suffix.length) === suffix)) {
          return rules[index][1];
        }
      }
      return "DIRECT";
    }
    """
}
