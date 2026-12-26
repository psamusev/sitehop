import Foundation

/// What the window's search field finds: the matching sites of every VPN and, when the text is a whole host or a link,
/// where the browser sends that host.
struct SiteSearch: Equatable {
    struct Group: Equatable {
        let vpn: String
        let domains: [String]
    }

    /// The VPNs that have a match, in profile order.
    let groups: [Group]
    /// The answer in one line: where the host goes, or how many sites match.
    let answer: String

    /// Nil when nothing is typed. A site matches when it contains the text. For a host it also matches when its rule covers
    /// the host, so a search for `www.example.com` shows `example.com` and `*.com` too.
    init?(_ text: String, in profiles: [(name: String, settings: ProfileSettings)]) {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !typed.isEmpty else { return nil }
        // A zone such as *.com is a site to look for, not a host the browser could open.
        let host = (try? lookupHost(typed)).flatMap { isZone($0) ? nil : $0 }
        let part = host ?? typed
        groups = profiles.compactMap { profile in
            let domains = profile.settings.domains.filter { domain in
                domain.contains(part) || host.map { ruleCovers(domain, host: $0) } == true
            }
            return domains.isEmpty ? nil : Group(vpn: profile.name, domains: domains)
        }
        let count = groups.reduce(0) { $0 + $1.domains.count }
        if let host {
            answer = describeRoute(host, in: profiles)
        } else if count == 0 {
            answer = "No site matches “\(typed)”."
        } else {
            answer = "\(count) site\(count == 1 ? " matches" : "s match") “\(typed)”."
        }
    }
}

/// Where the browser sends a host, in one line, by the same rules as the PAC.
func describeRoute(_ host: String, in profiles: [(name: String, settings: ProfileSettings)]) -> String {
    guard let route = matchingRoute(host, in: routes(profiles)),
          let vpn = profiles.first(where: { $0.settings.domains.contains(route.domain) })?.name else {
        return "Not routed: \(host) uses your normal connection."
    }
    return "\(host) goes through “\(vpn)”" + (route.domain == host ? "." : ", because of \(route.domain).")
}
