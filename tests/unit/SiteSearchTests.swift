import Foundation
import Testing
@testable import SiteHop

/// The window's search: which sites it shows for a text, grouped by VPN, and the answer above them.
struct SiteSearchTests {
    let profiles = [("Alpha", ["example.org", "*.com", "video.example"]), ("Beta", ["shop.example.org", "video.example"]), ("Off", [])]
        .enumerated().map { (name: $1.0, settings: ProfileSettings(domains: $1.1, port: firstProxyPort + $0)) }

    func found(_ text: String) -> [String: [String]]? {
        SiteSearch(text, in: profiles).map { Dictionary(uniqueKeysWithValues: $0.groups.map { ($0.vpn, $0.domains) }) }
    }

    @Test func nothingTypedIsNoSearch() {
        #expect(SiteSearch("", in: profiles) == nil)
        #expect(SiteSearch("  ", in: profiles) == nil)
    }

    @Test func partOfANameFindsItInEveryVPN() {
        #expect(found("EXAM") == ["Alpha": ["example.org", "video.example"], "Beta": ["shop.example.org", "video.example"]])
        #expect(SiteSearch("exam", in: profiles)?.answer == "4 sites match “exam”.")
        #expect(SiteSearch("shop", in: profiles)?.answer == "1 site matches “shop”.")
        #expect(SiteSearch("nowhere", in: profiles)?.answer == "No site matches “nowhere”.")
        #expect(found("nowhere") == [:])
    }

    @Test func aHostAlsoFindsTheRulesThatCoverIt() {
        #expect(found("https://a.shop.example.org/watch?v=1") == ["Alpha": ["example.org"], "Beta": ["shop.example.org"]])
        #expect(SiteSearch("a.shop.example.org", in: profiles)?.answer == "a.shop.example.org goes through “Beta”, because of shop.example.org.")
        #expect(found("any.com") == ["Alpha": ["*.com"]])
        #expect(SiteSearch("any.com", in: profiles)?.answer == "any.com goes through “Alpha”, because of *.com.")
    }

    @Test func aSiteInTwoVPNsGoesThroughTheFirst() {
        #expect(found("video.example") == ["Alpha": ["video.example"], "Beta": ["video.example"]])
        #expect(SiteSearch("video.example", in: profiles)?.answer == "video.example goes through “Alpha”.")
    }

    @Test func aHostWithoutARuleIsNotRouted() {
        #expect(SiteSearch("other.example", in: profiles)?.answer == "Not routed: other.example uses your normal connection.")
    }

    @Test func aZoneIsLookedForAsItIsListed() {
        #expect(found("*.com") == ["Alpha": ["*.com"]])
        #expect(SiteSearch("*.com", in: profiles)?.answer == "1 site matches “*.com”.")
    }
}
