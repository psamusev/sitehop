import Foundation
import Testing
@testable import SiteHop

private let sites = ["video.example", "files.example"]

@Suite struct PoolServerTests {
    @Test func reachableIsTrueOnlyWhenEverySiteHasPassed() {
        #expect(makeServer(1, passed: sites).reachable(for: sites) == true)
    }

    @Test func reachableIsFalseWhenAnySiteFailed() {
        #expect(makeServer(1, passed: ["video.example"], failed: ["files.example"]).reachable(for: sites) == false)
    }

    @Test func reachableIsUnknownWhenSomeSitesWereNeverTested() {
        #expect(makeServer(1, passed: ["video.example"]).reachable(for: sites) == nil)
        #expect(makeServer(1).reachable(for: sites) == nil)
    }

    @Test func aFailureCountsEvenWhenOtherSitesAreUntested() {
        #expect(makeServer(1, failed: ["video.example"]).reachable(for: sites) == false)
    }

    @Test func noSitesIsNeverReachable() {
        #expect(makeServer(1, passed: sites).reachable(for: []) == nil)
    }

    @Test func resultsOfSitesNoLongerListedAreIgnored() {
        let server = makeServer(1, passed: ["video.example"], failed: ["old.example"])
        #expect(server.reachable(for: ["video.example"]) == true)
    }

    @Test func aTunnelThatDidNotStartIsUnreachableWhateverTheResults() {
        #expect(makeServer(1, passed: sites, error: "tunnel didn’t start").reachable(for: sites) == false)
    }

    @Test func anErrorWithoutATestDateDoesNotCount() {
        var server = makeServer(1, passed: sites)
        server.error = "tunnel didn’t start"
        server.checkedAt = nil
        #expect(server.reachable(for: sites) == true)
    }

    @Test func uncheckedListsSitesWithoutAResult() {
        let server = makeServer(1, passed: ["video.example"])
        #expect(server.unchecked(in: sites) == ["files.example"])
    }

    @Test func uncheckedWithRecentAlsoListsResultsOlderThanADay() {
        let now = Date()
        let server = makeServer(1, passed: ["video.example"], at: now.addingTimeInterval(-recentResultLifetime - 1))
        #expect(server.unchecked(in: ["video.example"], now: now).isEmpty)
        #expect(server.unchecked(in: ["video.example"], recent: true, now: now) == ["video.example"])
    }

    @Test func aResultExactlyADayOldIsStillRecent() {
        let now = Date()
        let server = makeServer(1, passed: ["video.example"], at: now.addingTimeInterval(-recentResultLifetime))
        #expect(server.unchecked(in: ["video.example"], recent: true, now: now).isEmpty)
    }

    @Test func failedListsOnlyFailuresInTheGivenList() {
        let server = makeServer(1, passed: ["video.example"], failed: ["files.example", "old.example"])
        #expect(server.failed(in: sites) == ["files.example"])
    }
}

@Suite struct PoolRankTests {
    @Test func passedComesBeforeUntestedBeforeFailed() {
        let passed = Pool.rank(makeServer(1, passed: sites), sites)
        let untested = Pool.rank(makeServer(2), sites)
        let failed = Pool.rank(makeServer(3, failed: ["video.example"]), sites)
        #expect(passed < untested)
        #expect(untested < failed)
    }

    @Test func amongFailedServersFewerFailuresComeFirst() {
        let one = Pool.rank(makeServer(1, passed: ["files.example"], failed: ["video.example"]), sites)
        let two = Pool.rank(makeServer(2, failed: sites), sites)
        #expect(one < two)
    }

    @Test func manyFailuresNeverRankAsTheNextOutcome() {
        let many = (1...15).map { "site\($0).example" }
        let allFailed = Pool.rank(makeServer(1, failed: many), many)
        let untested = Pool.rank(makeServer(2), many)
        #expect(allFailed > untested)
        #expect(allFailed == Pool.rank(makeServer(3, failed: Array(many.prefix(9))), many))
    }

    @Test func aServerOutOfDNSRanksBehindEveryListedOne() {
        let unlistedPassed = Pool.rank(makeServer(1, inDNS: false, passed: sites), sites)
        let listedFailed = Pool.rank(makeServer(2, failed: sites), sites)
        #expect(unlistedPassed > listedFailed)
    }

    @Test func aServerWhoseTunnelFailedRanksAsFailed() {
        let broken = Pool.rank(makeServer(1, error: "tunnel didn’t start"), sites)
        #expect(broken > Pool.rank(makeServer(2), sites))
    }
}

@Suite struct PoolChooseTests {
    @Test func keepsTheCurrentServerWhileItHasNotFailed() {
        // 2 has passed everything and ranks better, but 1 is in use and untested, so it stays.
        let pool = makePool([makeServer(1), makeServer(2, passed: sites)], current: 1)
        #expect(Pool.choose(pool, domains: sites)?.address == "203.0.113.1")
    }

    @Test func leavesTheCurrentServerOnceASiteFailedOnIt() {
        let pool = makePool([makeServer(1, failed: ["video.example"]), makeServer(2), makeServer(3, passed: sites)], current: 1)
        #expect(Pool.choose(pool, domains: sites)?.address == "203.0.113.3")
    }

    @Test func leavesTheCurrentServerWhenItIsUnticked() {
        let pool = makePool([makeServer(1, enabled: false, passed: sites), makeServer(2)], current: 1)
        #expect(Pool.choose(pool, domains: sites)?.address == "203.0.113.2")
    }

    @Test func picksTheBestTickedServerWithNoCurrent() {
        let pool = makePool([makeServer(1, failed: sites), makeServer(2), makeServer(3, passed: sites), makeServer(4, enabled: false, passed: sites)])
        #expect(Pool.choose(pool, domains: sites)?.address == "203.0.113.3")
    }

    @Test func aCurrentAddressThatIsNotInTheListFallsBackToTheBest() {
        let pool = makePool([makeServer(1), makeServer(2, passed: sites)], current: 9)
        #expect(Pool.choose(pool, domains: sites)?.address == "203.0.113.2")
    }

    @Test func equalServersKeepTheirOrder() {
        let pool = makePool([makeServer(5), makeServer(3), makeServer(4)])
        #expect(Pool.choose(pool, domains: sites)?.address == "203.0.113.5")
    }

    @Test func whenEveryServerFailedTheLeastBadOneWins() {
        let pool = makePool([makeServer(1, failed: sites), makeServer(2, failed: ["video.example"])], current: 1)
        #expect(Pool.choose(pool, domains: sites)?.address == "203.0.113.2")
    }

    @Test func nothingWhenNoServerIsTicked() {
        #expect(Pool.choose(makePool([makeServer(1, enabled: false)]), domains: sites) == nil)
        #expect(Pool.choose(makePool([]), domains: sites) == nil)
    }
}

@Suite struct PoolAlternativesTests {
    @Test func leavesOutTheCurrentServerAndUntickedOnes() {
        let pool = makePool([makeServer(1), makeServer(2, enabled: false), makeServer(3), makeServer(4)], current: 1)
        #expect(addresses(Pool.alternatives(pool, domains: sites)) == ["203.0.113.3", "203.0.113.4"])
    }

    @Test func ordersByRankThenByPosition() {
        let pool = makePool([
            makeServer(1),
            makeServer(2, failed: sites),
            makeServer(3),
            makeServer(4, passed: sites),
            makeServer(5, inDNS: false, passed: sites),
            makeServer(6, failed: ["video.example"]),
        ], current: 1)
        #expect(addresses(Pool.alternatives(pool, domains: sites))
                == ["203.0.113.4", "203.0.113.3", "203.0.113.6", "203.0.113.2", "203.0.113.5"])
    }

    @Test func emptyWhenTheCurrentServerIsTheOnlyOne() {
        #expect(Pool.alternatives(makePool([makeServer(1)], current: 1), domains: sites).isEmpty)
    }

    @Test func withNoCurrentServerEveryTickedServerIsAnAlternative() {
        let pool = makePool([makeServer(1), makeServer(2)])
        #expect(addresses(Pool.alternatives(pool, domains: sites)) == ["203.0.113.1", "203.0.113.2"])
    }
}
