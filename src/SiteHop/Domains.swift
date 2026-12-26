import Foundation

/// The port the first profile's proxy listens on; later profiles take the next free ones.
let firstProxyPort = 8888

struct SetupError: LocalizedError {
    let message: String
    /// What the event log keeps of it, because the message can hold addresses and names.
    let code: EventCode?
    init(_ message: String, _ code: EventCode? = nil) {
        self.message = message
        self.code = code
    }
    var errorDescription: String? { message }
}

/// Whether an entry of a site list is a whole zone, such as `*.com` for every .com site. A zone has no page to load, so it
/// is left out wherever sites are checked or counted as checked.
func isZone(_ domain: String) -> Bool { domain.hasPrefix("*.") }

/// The entries of a site list that can be checked: all but the zones.
func withoutZones(_ domains: [String]) -> [String] { domains.filter { !isZone($0) } }

/// Parses one domain per line. `*.com` or `.com` is the whole zone, kept as `*.com`; a bare `com` is an error, so a typo isn't
/// taken for a zone. `*.example.com` is `example.com`, which covers its subdomains anyway. An empty list is allowed only with `allowEmpty`: it turns a profile off.
func parseDomains(_ text: String, allowEmpty: Bool = false) throws -> [String] {
    var seen = Set<String>()
    var domains: [String] = []
    let labelPattern = /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/

    for (index, line) in text.components(separatedBy: .newlines).enumerated() {
        var domain = line.trimmingCharacters(in: .whitespaces).lowercased()
        if domain.hasSuffix(".") { domain.removeLast() }
        if domain.isEmpty { continue }
        let masked = domain.hasPrefix("*.") || domain.hasPrefix(".")
        if masked { domain.removeFirst(domain.hasPrefix("*") ? 2 : 1) }
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard domain.utf8.count <= 253,
              labels.count >= (masked ? 1 : 2),
              labels.allSatisfy({ $0.wholeMatch(of: labelPattern) != nil }),
              labels.last?.contains(where: { $0.isASCII && $0.isLetter }) == true else {
            throw SetupError("Line \(index + 1) needs a domain such as example.com, or *.com for every .com site.")
        }
        if labels.count == 1 { domain = "*." + domain }
        if seen.insert(domain).inserted { domains.append(domain) }
    }
    guard allowEmpty || !domains.isEmpty else { throw SetupError("Enter at least one domain.") }
    guard domains.count <= 200 else { throw SetupError("Enter up to 200 domains.") }
    return domains
}

/// The site typed or pasted into "Add a site": a domain, or a link reduced to its host. "www." is kept, because the
/// rule covers subdomains only below what is listed. Throws when no domain is left.
func siteHost(_ text: String) throws -> String {
    guard let domain = try? parseDomains(hostPart(text)).first else {
        throw SetupError("“\(text)” isn’t a site. Type a domain such as example.com, paste a link, or type *.com for every .com site.")
    }
    return domain
}

/// What stands for the host in a link or a typed address.
private func hostPart(_ text: String) -> String {
    var site = text.trimmingCharacters(in: .whitespacesAndNewlines)
    // Only a scheme at the start: a link can hold another one, as in example.com/login?next=https://other.example.
    if let range = site.range(of: "://"), !site[..<range.lowerBound].contains(where: { "/?#".contains($0) }) {
        site = String(site[range.upperBound...])
    }
    site = String(site.prefix { !"/?#".contains($0) })
    if let at = site.lastIndex(of: "@") { site = String(site[site.index(after: at)...]) }
    if let colon = site.firstIndex(of: ":") { site = String(site[..<colon]) }
    return site
}

/// The host to look up in the rules. Takes more than `siteHost`, because a browser opens more than can be listed: names
/// with an underscore, and international names, which the browser gives the PAC in their ASCII form (`xn--…`).
func lookupHost(_ text: String) throws -> String {
    do { return try siteHost(text) } catch {
        var address = URLComponents()
        address.host = hostPart(text)
        var host = (address.encodedHost ?? "").lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard host.utf8.count <= 253, labels.count >= 2, labels.allSatisfy({ $0.wholeMatch(of: /[a-z0-9_-]{1,63}/) != nil }),
              labels.last?.contains(where: \.isLetter) == true else { throw error }
        return host
    }
}

/// The list with `old` changed to what `text` names, in the same place. `text` is read as in "Add a site", so a link
/// becomes its host. Throws when it isn't a site or names another site of the list; the list is unchanged when it
/// names `old` again.
func replaceSite(_ old: String, with text: String, in domains: [String]) throws -> [String] {
    let site = try siteHost(text)
    guard let index = domains.firstIndex(of: old) else { throw SetupError("\(old) isn’t in the list anymore.") }
    guard site != old else { return domains }
    guard !domains.contains(site) else { throw SetupError("\(site) is in the list already.") }
    var result = domains
    result[index] = site
    return result
}

/// One rule of the PAC: a domain with its subdomains, or a whole zone such as `*.com`, goes to the proxy on `port`.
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

/// The end of the host names a rule covers: the domain itself, or `com` for the zone `*.com`.
func ruleSuffix(_ domain: String) -> String { isZone(domain) ? String(domain.dropFirst(2)) : domain }

/// Whether a rule takes a host, as in the PAC: the domain itself or anything under it.
func ruleCovers(_ domain: String, host: String) -> Bool {
    let suffix = ruleSuffix(domain)
    return host == suffix || host.hasSuffix("." + suffix)
}

/// The routes in the order the PAC tries them: the longest first, and equally long ones as they come.
func pacOrder(_ routes: [Route]) -> [Route] {
    routes.enumerated()
        .sorted { (ruleSuffix($0.element.domain).count, -$0.offset) > (ruleSuffix($1.element.domain).count, -$1.offset) }
        .map(\.element)
}

/// The route the PAC picks for a lowercase host without a trailing dot; nil when it uses the normal connection.
func matchingRoute(_ host: String, in routes: [Route]) -> Route? {
    pacOrder(routes).first { ruleCovers($0.domain, host: host) }
}

func makePAC(_ domains: [String], blocking: Bool) throws -> String {
    try makePAC(routes: domains.map { Route(domain: $0, port: firstProxyPort) }, blocking: blocking)
}

/// The longest matching domain decides, so `video.example.com` in one profile beats `example.com` in another, and both
/// beat the zone `*.com`.
///
/// With `blocking`, a listed site gets only its proxy, so it doesn't load while nothing listens on the port. Without it,
/// the normal connection follows. A browser then avoids the failed address for 5 minutes, also when the VPN is back
/// after a few seconds, as in a server switch. So the same port comes a second time under a name that changes every
/// 10 seconds, which the browser hasn't marked as failed. Browsers resolve `*.localhost` to the loopback themselves,
/// trying ::1 first, which another program could be using; that is why the plain address comes before it.
func makePAC(routes: [Route], blocking: Bool) throws -> String {
    let sorted = pacOrder(routes).map { [ruleSuffix($0.domain), "\($0.port)"] }
    let json = String(decoding: try JSONSerialization.data(withJSONObject: sorted), as: UTF8.self)
    let answer = blocking
        ? #"return "PROXY 127.0.0.1:" + port;"#
        : #"return "PROXY 127.0.0.1:" + port + "; PROXY t" + Math.floor(Date.now() / 10000) + ".localhost:" + port + "; DIRECT";"#
    return """
    function FindProxyForURL(url, host) {
      host = host.toLowerCase().replace(/\\.$/, "");
      var rules = \(json);
      for (var index = 0; index < rules.length; index++) {
        var domain = rules[index][0];
        var suffix = "." + domain;
        if (host === domain ||
            (host.length > suffix.length && host.slice(-suffix.length) === suffix)) {
          var port = rules[index][1];
          \(answer)
        }
      }
      return "DIRECT";
    }
    """
}

/// Up to `limit` domain names joined by commas, then "and N more".
func listDomains(_ domains: [String], limit: Int = 3) -> String {
    guard domains.count > limit else { return domains.joined(separator: ", ") }
    return domains.prefix(limit).joined(separator: ", ") + " and \(domains.count - limit) more"
}

/// What a change of a domain list adds and removes.
struct DomainChange: Equatable {
    var added: [String]
    var removed: [String]
    var isEmpty: Bool { added.isEmpty && removed.isEmpty }

    init(added: [String], removed: [String]) {
        self.added = added
        self.removed = removed
    }

    init(from old: [String], to new: [String]) {
        added = new.filter { !old.contains($0) }
        removed = old.filter { !new.contains($0) }
    }

    /// "1 domain added, 2 removed", or nil when nothing changed.
    var summary: String? {
        var parts: [String] = []
        if !added.isEmpty { parts.append("\(added.count) domain\(added.count == 1 ? "" : "s") added") }
        if !removed.isEmpty { parts.append("\(removed.count) \(parts.isEmpty ? "domain\(removed.count == 1 ? "" : "s") " : "")removed") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
