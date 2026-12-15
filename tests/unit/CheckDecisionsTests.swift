import Testing
@testable import SiteHop

private let sites = ["video.example", "files.example", "cdn.example"]

@Suite struct SitesToCheckTests {
    @Test func aFullCheckCoversEverySiteAndIgnoresResults() {
        var read = false
        let targets = sitesToCheck(domains: sites, unchecked: { read = true; return ["cdn.example"] }(), full: true)
        #expect(targets == sites)
        #expect(!read)
    }

    @Test func aPartialCheckCoversOnlyTheUncheckedSites() {
        #expect(sitesToCheck(domains: sites, unchecked: ["cdn.example"], full: false) == ["cdn.example"])
    }

    @Test func aPartialCheckWithNothingPendingCoversEverySite() {
        #expect(sitesToCheck(domains: sites, unchecked: [], full: false) == sites)
    }

    @Test func noSitesMeansNothingToCheck() {
        #expect(sitesToCheck(domains: [], unchecked: [], full: false).isEmpty)
        #expect(sitesToCheck(domains: [], unchecked: [], full: true).isEmpty)
    }
}

@Suite struct SitesToCheckWhenReadyTests {
    private func targets(full: Bool, wasReady: Bool, serverChanged: Bool) -> [String] {
        sitesToCheckWhenReady(planned: ["cdn.example"], domains: sites, full: full, wasReady: wasReady, serverChanged: serverChanged)
    }

    @Test func aPartialCheckOnTheSameReadyServerKeepsItsPlan() {
        #expect(targets(full: false, wasReady: true, serverChanged: false) == ["cdn.example"])
    }

    @Test func aPartialCheckOnATunnelThatWasNotReadyCoversEverySite() {
        #expect(targets(full: false, wasReady: false, serverChanged: false) == sites)
    }

    @Test func aPartialCheckAfterTheServerChangedCoversEverySite() {
        #expect(targets(full: false, wasReady: true, serverChanged: true) == sites)
    }

    @Test func aFullCheckKeepsItsPlan() {
        #expect(targets(full: true, wasReady: false, serverChanged: true) == ["cdn.example"])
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
        #expect(watchAction(state: .ready, checking: false, serverTesting: false) == .check)
    }

    @Test func aFailedTunnelIsRestarted() {
        #expect(watchAction(state: .failed("Docker stopped"), checking: false, serverTesting: false) == .restart)
    }

    @Test func aTunnelThatIsStartingOrStoppedIsLeftAlone() {
        #expect(watchAction(state: .starting, checking: false, serverTesting: false) == .nothing)
        #expect(watchAction(state: .idle, checking: false, serverTesting: false) == .nothing)
    }

    @Test func aBusyVPNIsLeftAloneWhateverItsState() {
        for state in [Tunnel.State.ready, .failed("Docker stopped"), .starting, .idle] {
            #expect(watchAction(state: state, checking: true, serverTesting: false) == .nothing)
            #expect(watchAction(state: state, checking: false, serverTesting: true) == .nothing)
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
}
