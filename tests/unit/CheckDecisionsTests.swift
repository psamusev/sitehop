import Foundation
import Testing
@testable import SiteHop

private let sites = ["video.example", "files.example", "cdn.example"]

private let yesterday = Date().addingTimeInterval(-recentResultLifetime - 60)

@Suite struct SiteAnswerTests {
    @Test func whatEachStatusMeans() {
        for status in [200, 204, 301, 302, 399, 404, 405, 410] { #expect(siteAnswer(status: status) == .reached, "\(status)") }
        for status in [400, 401, 403, 421, 429] { #expect(siteAnswer(status: status) == .refused, "\(status)") }
        for status in [0, 451, 500, 502, 503] { #expect(siteAnswer(status: status) == .failed, "\(status)") }
    }
}

@Suite struct ServerAfterTestTests {
    private let sites = ["video.example"]
    private func next(_ servers: [PoolServer], passed: String? = nil, stay: Bool = false) -> String? {
        serverAfterTest(makePool(servers, current: 2), passed: passed, before: "203.0.113.1", domains: sites, stay: stay)
    }

    @Test func afterATestOfEveryServerTheTunnelMovesOnlyWhenItsOwnFails() {
        #expect(next([makeServer(1, passed: sites), makeServer(2, passed: sites)], passed: "203.0.113.2", stay: true) == "203.0.113.1")
        #expect(next([makeServer(1, failed: sites), makeServer(2, passed: sites)], passed: "203.0.113.2", stay: true) == "203.0.113.2")
    }

    @Test func theServerThatPassedIsUsed() {
        #expect(next([makeServer(1, passed: sites), makeServer(2, passed: sites)], passed: "203.0.113.2") == "203.0.113.2")
    }

    @Test func withoutOneTheServerUsedBeforeIsKeptWhenNoSiteFailsOnIt() {
        #expect(next([makeServer(1, passed: sites), makeServer(2)]) == "203.0.113.1")
    }

    @Test func aServerThatFailsOrIsUntickedIsNotKept() {
        #expect(next([makeServer(1, failed: sites), makeServer(2)]) == nil)
        #expect(next([makeServer(1, enabled: false, passed: sites), makeServer(2)]) == nil)
    }
}

@Suite struct SitesToCheckTests {
    @Test func aFullCheckCoversEverySiteAndIgnoresResults() {
        var read = false
        let targets = sitesToCheck(.everySite, domains: sites, server: { read = true; return makeServer(1, passed: sites) }())
        #expect(targets == sites)
        #expect(!read)
    }

    @Test func addingASiteChecksOnlyThatSite() {
        let server = makeServer(1, passed: ["video.example"], failed: ["files.example"])
        #expect(sitesToCheck(.newSites, domains: sites, server: server) == ["cdn.example"])
    }

    @Test func nothingIsCheckedWhenNoSiteIsNew() {
        #expect(sitesToCheck(.newSites, domains: sites, server: makeServer(1, passed: sites)).isEmpty)
        // An old result still counts: the 10-minute watch refreshes it.
        #expect(sitesToCheck(.newSites, domains: sites, server: makeServer(1, passed: sites, at: yesterday)).isEmpty)
    }

    @Test func aServerThatJustPassedIsNotCheckedAgain() {
        #expect(sitesToCheck(.afterServerTest, domains: sites, server: makeServer(1, passed: sites)).isEmpty)
    }

    @Test func afterAServerTestTheSitesAddedMeanwhileAndTheFailedOnesAreChecked() {
        let server = makeServer(1, passed: ["video.example"], failed: ["files.example"])
        #expect(sitesToCheck(.afterServerTest, domains: sites, server: server) == ["files.example", "cdn.example"])
    }

    @Test func afterAServerTestOldPassesAreCheckedAgain() {
        #expect(sitesToCheck(.afterServerTest, domains: sites, server: makeServer(1, passed: sites, at: yesterday)) == sites)
    }

    @Test func withNoKnownServerEverySiteIsChecked() {
        #expect(sitesToCheck(.newSites, domains: sites, server: nil) == sites)
        #expect(sitesToCheck(.afterServerTest, domains: sites, server: nil) == sites)
    }

    @Test func noSitesMeansNothingToCheck() {
        #expect(sitesToCheck(.newSites, domains: [], server: nil).isEmpty)
        #expect(sitesToCheck(.everySite, domains: [], server: nil).isEmpty)
    }
}

@Suite struct SitesToCheckWhenReadyTests {
    private func targets(_ scope: CheckScope, planned: [String] = ["cdn.example"], wasReady: Bool, serverChanged: Bool) -> [String] {
        sitesToCheckWhenReady(scope, planned: planned, domains: sites, wasReady: wasReady, serverChanged: serverChanged)
    }

    @Test func aPartialCheckOnTheSameReadyServerKeepsItsPlan() {
        #expect(targets(.newSites, wasReady: true, serverChanged: false) == ["cdn.example"])
        #expect(targets(.afterServerTest, planned: [], wasReady: true, serverChanged: false).isEmpty)
    }

    @Test func aPartialCheckOnATunnelThatWasNotReadyCoversEverySite() {
        #expect(targets(.newSites, wasReady: false, serverChanged: false) == sites)
        #expect(targets(.afterServerTest, planned: [], wasReady: false, serverChanged: false) == sites)
    }

    @Test func aPartialCheckAfterTheServerChangedCoversEverySite() {
        #expect(targets(.newSites, wasReady: true, serverChanged: true) == sites)
    }

    @Test func aFullCheckKeepsItsPlan() {
        #expect(targets(.everySite, wasReady: false, serverChanged: true) == ["cdn.example"])
    }
}

@Suite struct SitesToTestTests {
    private let server = makeServer(1, passed: ["video.example"], failed: ["files.example"])

    @Test func withoutReuseEverySiteIsTested() {
        #expect(sitesToTest(sites, on: server, reusing: .none) == sites)
    }

    @Test func testAllServersSkipsEveryRecentResult() {
        #expect(sitesToTest(sites, on: server, reusing: .recent) == ["cdn.example"])
    }

    @Test func aSwitchForANewSiteSkipsOnlyRecentPasses() {
        #expect(sitesToTest(sites, on: server, reusing: .recentPasses) == ["files.example", "cdn.example"])
    }

    @Test func oldResultsAreNotReused() {
        let old = makeServer(1, passed: sites, at: yesterday)
        #expect(sitesToTest(sites, on: old, reusing: .recent) == sites)
        #expect(sitesToTest(sites, on: old, reusing: .recentPasses) == sites)
    }

    @Test func aServerThatDidNotStartOrIsUnknownIsTestedWithEverySite() {
        let broken = makeServer(1, passed: sites, error: "no tunnel")
        for reusing in [ReusedResults.recent, .recentPasses] {
            #expect(sitesToTest(sites, on: broken, reusing: reusing) == sites)
            #expect(sitesToTest(sites, on: nil, reusing: reusing) == sites)
        }
    }
}

@Suite struct FailureOutcomeTests {
    private func outcome(failed: [String], downEverywhere: [String] = [], failsOnEveryServer: Set<String> = [],
                         watch: Bool = false, allowSwitch: Bool = true) -> FailureOutcome {
        failureOutcome(failed: failed, downEverywhere: downEverywhere, failsOnEveryServer: failsOnEveryServer, watch: watch,
                       allowSwitch: allowSwitch)
    }

    @Test func noFailureDoesNothing() {
        #expect(outcome(failed: []) == .nothing)
        #expect(outcome(failed: [], watch: true, allowSwitch: false) == .nothing)
    }

    @Test func aFailureStartsASwitch() {
        #expect(outcome(failed: ["video.example"]) == .switchServer)
    }

    @Test func aFailureDoesNotSwitchWhenSwitchingIsNotAllowed() {
        // The check that follows a switch must not start another one.
        #expect(outcome(failed: ["video.example"], allowSwitch: false) == .nothing)
    }

    @Test func aSiteThatFailedOnEveryServerTriedKeepsTheServer() {
        #expect(outcome(failed: ["video.example"], failsOnEveryServer: ["video.example"])
                == .failsOnEveryServer(["video.example"]))
    }

    @Test func aNewFailureSwitchesEvenWhenAnotherSiteFailedOnEveryServer() {
        #expect(outcome(failed: ["video.example", "files.example"], failsOnEveryServer: ["video.example"]) == .switchServer)
    }

    @Test func theWarningNamesEveryFailedSiteInOrder() {
        #expect(outcome(failed: ["files.example", "video.example"], failsOnEveryServer: ["video.example", "files.example"])
                == .failsOnEveryServer(["files.example", "video.example"]))
    }

    @Test func aWindowCheckSwitchesEvenWhenTheSiteIsDownOnTheNormalRouteToo() {
        #expect(outcome(failed: ["video.example"], downEverywhere: ["video.example"]) == .switchServer)
    }

    @Test func theWatchIgnoresSitesThatAreDownOnTheNormalRouteToo() {
        #expect(outcome(failed: ["video.example"], downEverywhere: ["video.example"], watch: true) == .mayBeDown)
    }

    @Test func theWatchStillSwitchesForASiteOnlyTheTunnelFails() {
        #expect(outcome(failed: ["video.example", "files.example"], downEverywhere: ["video.example"], watch: true)
                == .switchServer)
    }

    @Test func theWatchWarnsAboutTheSitesThatDidNotAnswerEvenWhenItMaySwitch() {
        // The sites down everywhere are not in the warning about failing on every server.
        #expect(outcome(failed: ["video.example", "files.example"], downEverywhere: ["video.example"],
                        failsOnEveryServer: ["files.example"], watch: true) == .failsOnEveryServer(["files.example"]))
    }

    @Test func downEverywhereWithSwitchingNotAllowedStillWarnsDuringTheWatch() {
        #expect(outcome(failed: ["video.example"], downEverywhere: ["video.example"], watch: true, allowSwitch: false) == .mayBeDown)
    }
}

@Suite struct WatchActionTests {
    @Test func aReadyTunnelIsChecked() {
        #expect(watchAction(state: .ready, checking: false, serverTesting: false, domains: ["video.example"]) == .check)
    }

    @Test func aFailedTunnelIsRestarted() {
        #expect(watchAction(state: .failed("Docker stopped"), checking: false, serverTesting: false, domains: ["video.example"]) == .restart)
    }

    @Test func aTunnelThatIsStartingOrStoppedIsLeftAlone() {
        #expect(watchAction(state: .starting, checking: false, serverTesting: false, domains: ["video.example"]) == .nothing)
        #expect(watchAction(state: .idle, checking: false, serverTesting: false, domains: ["video.example"]) == .nothing)
    }

    @Test func aBusyVPNIsLeftAloneWhateverItsState() {
        for state in [Tunnel.State.ready, .failed("Docker stopped"), .starting, .idle] {
            #expect(watchAction(state: state, checking: true, serverTesting: false, domains: ["video.example"]) == .nothing)
            #expect(watchAction(state: state, checking: false, serverTesting: true, domains: ["video.example"]) == .nothing)
        }
    }
}

@Suite struct SwitchCandidatesTests {
    private let sites = ["video.example"]

    @Test func triesTheBestFiveOtherServersInOrder() {
        // 1 is in use; 2 failed; 3 to 6 are untested; 7 and 8 have passed, so they come first.
        let pool = makePool([
            makeServer(1), makeServer(2, failed: sites), makeServer(3), makeServer(4), makeServer(5), makeServer(6),
            makeServer(7, passed: sites), makeServer(8, passed: sites),
        ], current: 1)
        #expect(addresses(switchCandidates(pool, domains: sites))
                == ["203.0.113.7", "203.0.113.8", "203.0.113.3", "203.0.113.4", "203.0.113.5"])
    }

    @Test func triesFewerWhenFewerAreLeft() {
        let pool = makePool([makeServer(1), makeServer(2), makeServer(3, enabled: false)], current: 1)
        #expect(addresses(switchCandidates(pool, domains: sites)) == ["203.0.113.2"])
    }

    @Test func triesNoneWhenTheCurrentServerIsTheOnlyTickedOne() {
        let pool = makePool([makeServer(1), makeServer(2, enabled: false)], current: 1)
        #expect(switchCandidates(pool, domains: sites).isEmpty)
    }

    @Test func forANewSiteServersWithPassesForTheOtherSitesComeFirst() {
        let sites = ["video.example", "files.example", "new.example"]
        let pool = makePool([
            makeServer(1), makeServer(2), makeServer(3, passed: ["video.example"]),
            makeServer(4, passed: ["video.example", "files.example"], at: yesterday),
            makeServer(5, passed: ["video.example", "files.example"]), makeServer(6, failed: ["files.example"]),
        ], current: 1)
        #expect(addresses(switchCandidates(pool, domains: sites, reusing: .recentPasses))
                == ["203.0.113.5", "203.0.113.3", "203.0.113.2", "203.0.113.4", "203.0.113.6"])
        #expect(addresses(switchCandidates(pool, domains: sites))
                == ["203.0.113.2", "203.0.113.3", "203.0.113.4", "203.0.113.5", "203.0.113.6"])
    }
}

/// When failed server tests make SiteHop pause the VPN, to see whether its plan allows only one connection.
@Suite struct ConnectionLimitTests {
    @Test func aRefusedLoginIsSuspiciousAtOnceAndOtherFailuresAfterTwo() {
        var watch = ConnectionLimitWatch(extraConnectionWorks: false)
        let answer1 = watch.suspects(.loginRefused, last: false)
        #expect(answer1)
        let answer2 = watch.suspects(.failed, last: false)
        #expect(!answer2)
        let answer3 = watch.suspects(.failed, last: false)
        #expect(answer3)
    }

    @Test func theOnlyServerIsEnough() {
        var watch = ConnectionLimitWatch(extraConnectionWorks: false)
        let answer4 = watch.suspects(.failed, last: true)
        #expect(answer4)
    }

    @Test func onceATestHasConnectedOnlyARefusedLoginIsSuspicious() {
        var watch = ConnectionLimitWatch(extraConnectionWorks: false)
        let answer5 = watch.suspects(.connected, last: false)
        #expect(!answer5)
        for _ in 0..<5 {
            let suspicious = watch.suspects(.failed, last: true)
            #expect(!suspicious)
        }
        let answer6 = watch.suspects(.loginRefused, last: false)
        #expect(answer6)
    }

    @Test func aPauseInVainMakesTheNextOneRarer() {
        var watch = ConnectionLimitWatch(extraConnectionWorks: false)
        _ = watch.suspects(.failed, last: false)
        let answer7 = watch.suspects(.failed, last: false)
        #expect(answer7)
        watch.pauseDidNotHelp()
        let answer8 = watch.suspects(.loginRefused, last: true)
        #expect(!answer8)
        let answer9 = watch.suspects(.failed, last: false)
        #expect(answer9)
    }

    @Test func aLimitIsForgottenAfterAWeek() {
        var pool = makePool([])
        #expect(!pool.testsNeedPause())
        pool.extraConnection = ExtraConnection(works: true)
        #expect(!pool.testsNeedPause())
        pool.extraConnection = ExtraConnection(works: false)
        #expect(pool.testsNeedPause())
        #expect(!pool.testsNeedPause(now: Date().addingTimeInterval(8 * 24 * 3600)))
    }
}

/// How many servers are tested at once, and whose fault a failure among several is.
@Suite struct TestsAtOnceTests {
    @Test func anUnknownPlanGetsWhatTheUserChose() {
        #expect(TestsAtOnce().allowed(3) == 3)
        #expect(TestsAtOnce().allowed(0) == 1)
    }

    @Test func aLimitHoldsForAWeek() {
        var limits = TestsAtOnce()
        limits.failed(at: 3)
        #expect(limits.allowed(5) == 2)
        #expect(limits.allowed(1) == 1)
        #expect(limits.allowed(5, now: Date().addingTimeInterval(8 * 24 * 3600)) == 5)
        limits.failed(at: 2)
        #expect(limits.allowed(5) == 1)
    }

    @Test func aTestWithoutOthersSetsNoLimit() {
        var limits = TestsAtOnce()
        limits.failed(at: 1)
        #expect(limits == TestsAtOnce())
    }

    @Test func aFailureCountsOnceThatManyHaveWorkedTogether() {
        var limits = TestsAtOnce()
        #expect(limits.needsTestAlone(.failed, silent: false, count: 2))
        limits.connected(2)
        #expect(!limits.needsTestAlone(.failed, silent: false, count: 2))
        #expect(limits.needsTestAlone(.failed, silent: false, count: 3))
        // What worked before the plan or another device changed proves nothing any more.
        limits.failed(at: 2)
        #expect(limits.needsTestAlone(.failed, silent: false, count: 2))
    }

    @Test func aRefusedLoginOrALostConnectionIsAlwaysTestedAgain() {
        var limits = TestsAtOnce()
        limits.connected(2)
        #expect(limits.needsTestAlone(.loginRefused, silent: false, count: 2))
        #expect(limits.needsTestAlone(.connected, silent: true, count: 2))
        #expect(!limits.needsTestAlone(.connected, silent: false, count: 2))
    }

    @Test func theLimitsAreStoredWithTheServers() throws {
        var pool = makePool([makeServer(1)])
        pool.testsAtOnce = TestsAtOnce()
        pool.testsAtOnce?.connected(3)
        let copy = try JSONDecoder().decode(ServerPool.self, from: JSONEncoder().encode(pool))
        #expect(copy.testsAtOnce == pool.testsAtOnce)
    }
}

/// Which server a tunnel start tries after its own didn't connect.
@Suite struct FailedStartTests {
    private let sites = ["video.example"]

    private func next(_ pool: ServerPool, failed: [Int], earlier: Set<String> = []) -> String? {
        serverAfterFailedStart(pool, failed: failed.map { "203.0.113.\($0)" }, earlier: earlier, domains: sites)?.address
    }

    @Test func theBestTickedServerIsNextAndNoneTwice() {
        let pool = makePool([makeServer(1), makeServer(2, enabled: false), makeServer(3), makeServer(4, passed: sites)], current: 1)
        #expect(next(pool, failed: [1]) == "203.0.113.4")
        #expect(next(pool, failed: [1, 4]) == "203.0.113.3")
        #expect(next(pool, failed: [1, 4, 3]) == nil)
    }

    @Test func aStartTriesAsManyServersAsASwitch() {
        let pool = makePool((1...9).map { makeServer($0) }, current: 1)
        #expect(next(pool, failed: Array(1...5)) == "203.0.113.6")
        #expect(next(pool, failed: Array(1...6)) == nil)
    }

    @Test func serversThatFailedAnEarlierStartComeLast() {
        let pool = makePool((1...4).map { makeServer($0) }, current: 1)
        #expect(next(pool, failed: [1], earlier: ["203.0.113.2", "203.0.113.3"]) == "203.0.113.4")
        #expect(next(pool, failed: [1, 4], earlier: ["203.0.113.2", "203.0.113.3"]) == "203.0.113.2")
    }
}
