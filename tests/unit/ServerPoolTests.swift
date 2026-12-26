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

/// A site that refuses every server (403) is unclear rather than failing.
@Suite struct UnclearSitesTests {
    private let site = ["files.example"]

    private func settled(_ servers: [PoolServer]) -> ServerPool {
        var pool = makePool(servers, current: 1)
        pool.settleUnclearSites()
        return pool
    }

    private func unclear(_ servers: [PoolServer]) -> Bool { settled(servers).servers[0].unclear(in: site) == site }

    @Test func aSiteThatRefusesEveryTickedServerIsUnclearAndCountsAgainstNone() {
        let pool = settled([makeServer(1, refused: site), makeServer(2, refused: site), makeServer(3, enabled: false)])
        for server in pool.servers.prefix(2) {
            #expect(server.unclear(in: site) == site)
            #expect(server.failed(in: site).isEmpty)
            #expect(server.reachable(for: site) == true)
            #expect(server.withoutRecentPass(in: site).isEmpty)
        }
    }

    @Test func aRefusalIsAFailureUntilTheOtherServersAreTried() {
        let pool = settled([makeServer(1, refused: site), makeServer(2)])
        #expect(pool.servers[0].failed(in: site) == site)
        #expect(pool.servers[0].reachable(for: site) == false)
    }

    @Test func asManyServersAsASwitchCoversAreEnough() {
        let untried = (10...12).map { makeServer($0) }
        #expect(!unclear((1...5).map { makeServer($0, refused: site) } + untried))
        #expect(unclear((1...6).map { makeServer($0, refused: site) } + untried))
    }

    @Test func aSiteThatOpensOnOneServerIsBlockedOnTheOthers() {
        #expect(!unclear([makeServer(1, refused: site), makeServer(2, passed: site)]))
    }

    @Test func anotherKindOfFailureIsNotARefusal() {
        #expect(!unclear([makeServer(1, refused: site), makeServer(2, failed: site)]))
        #expect(!unclear([makeServer(1, failed: site), makeServer(2, failed: site)]))
    }

    @Test func anOldFailureWithoutAStatusSaysNothing() {
        let dayAgo = Date(timeIntervalSinceNow: -recentResultLifetime - 60)
        let old = (10...16).map { makeServer($0, failed: site, at: dayAgo) }
        // As after an update from 1.0.0, which stored a 403 without its status.
        #expect(unclear((1...6).map { makeServer($0, refused: site) } + old))
        #expect(!unclear([makeServer(1, refused: site)] + old))
        #expect(!unclear([makeServer(1, refused: site), makeServer(2, passed: site, at: dayAgo)]))
    }

    @Test func aServerWhoseTunnelDidNotStartCountsAsTried() {
        #expect(unclear([makeServer(1, refused: site), makeServer(2, error: "no tunnel")]))
    }

    @Test func anUnclearSiteStaysSoWhenAServerIsAddedOrRefusesItAgain() {
        var pool = settled([makeServer(1, refused: site), makeServer(2, refused: site)])
        pool.servers.append(makeServer(3))
        pool.settleUnclearSites()
        #expect(pool.servers[0].unclear(in: site) == site)
        // The result of a test is used before the sites are settled, so a switch for another site can choose this server.
        pool.record(at: 2, domains: site, failed: site, refused: ["files.example": 403])
        #expect(pool.servers[2].reachable(for: site) == true)
    }

    @Test func anUnclearSiteThatOpensSomewhereFailsOnTheOthersAgain() {
        var pool = settled([makeServer(1, refused: site), makeServer(2, refused: site)])
        pool.record(at: 1, domains: site, failed: [], refused: [:])
        pool.settleUnclearSites()
        #expect(pool.servers[0].failed(in: site) == site)
        #expect(pool.servers[1].reachable(for: site) == true)
    }

    @Test func anUnclearSiteThatStopsAnsweringFails() {
        var pool = settled([makeServer(1, refused: site), makeServer(2, refused: site)])
        pool.record(at: 0, domains: site, failed: site, refused: [:])
        pool.settleUnclearSites()
        #expect(pool.servers[0].failed(in: site) == site)
        #expect(pool.servers[1].unclear(in: site) == site)
    }
}
