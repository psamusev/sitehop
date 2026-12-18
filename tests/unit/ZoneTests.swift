import Foundation
import Testing
@testable import SiteHop

/// Whole zones such as `*.com` have no page to load, so they are left out of every check, server test and ranking.
struct ZoneTests {
    let mixed = ["*.com", "video.example"]
    let zonesOnly = ["*.com", "*.org"]
    let dayAgo = Date(timeIntervalSinceNow: -25 * 3600)

    @Test func everyCheckLeavesZonesOut() {
        for scope in [CheckScope.everySite, .newSites, .afterServerTest] {
            #expect(sitesToCheck(scope, domains: mixed, server: nil) == ["video.example"])
            #expect(sitesToCheck(scope, domains: mixed, server: makeServer(1)) == ["video.example"])
            #expect(sitesToCheck(scope, domains: zonesOnly, server: makeServer(1)).isEmpty)
        }
        #expect(sitesToCheckWhenReady(.newSites, planned: [], domains: mixed, wasReady: false, serverChanged: false) == ["video.example"])
        #expect(makeServer(1, error: "no start").withoutRecentPass(in: mixed) == ["video.example"])
    }

    @Test func everyServerTestLeavesZonesOut() {
        for reusing in [ReusedResults.none, .recent, .recentPasses] {
            for server in [nil, makeServer(1), makeServer(1, error: "no start")] {
                #expect(sitesToTest(mixed, on: server, reusing: reusing) == ["video.example"])
                #expect(sitesToTest(zonesOnly, on: server, reusing: reusing).isEmpty)
            }
        }
    }

    @Test func aServerPassesWhenItsSitesDoWhateverTheZones() {
        #expect(makeServer(1, passed: ["video.example"]).reachable(for: mixed) == true)
        #expect(makeServer(1, failed: ["video.example"]).reachable(for: mixed) == false)
        #expect(makeServer(1).reachable(for: mixed) == nil)
    }

    @Test func withOnlyZonesAServerPassesOnceItsTunnelStarted() {
        var server = makeServer(1)
        #expect(server.reachable(for: zonesOnly) == nil)
        server.record(domains: [], failed: [])
        #expect(server.reachable(for: zonesOnly) == true)
        #expect(server.reachable(for: []) == nil)
        #expect(makeServer(1, error: "no start").reachable(for: zonesOnly) == false)
    }

    @Test func withOnlyZonesAServerTestStartsTheTunnelUnlessItConnectedRecently() {
        var recent = makeServer(1), old = makeServer(2)
        recent.record(domains: [], failed: [])
        old.record(domains: [], failed: [], at: dayAgo)
        #expect(needsServerTest(zonesOnly, on: nil, reusing: .recent))
        #expect(needsServerTest(zonesOnly, on: makeServer(3), reusing: .recent))
        #expect(needsServerTest(zonesOnly, on: makeServer(3, error: "no start"), reusing: .recent))
        #expect(needsServerTest(zonesOnly, on: old, reusing: .recent))
        #expect(needsServerTest(zonesOnly, on: recent, reusing: .none))
        #expect(!needsServerTest(zonesOnly, on: recent, reusing: .recent))
    }

    @Test func withSitesAServerTestRunsOnlyWhenASiteNeedsIt() {
        #expect(!needsServerTest(mixed, on: makeServer(1, passed: ["video.example"]), reusing: .recent))
        #expect(needsServerTest(mixed, on: makeServer(1), reusing: .recent))
    }

    @Test func theWatchChecksTheConnectionOfAVPNWithOnlyZones() {
        #expect(watchAction(state: .ready, checking: false, serverTesting: false, domains: zonesOnly) == .checkConnection)
        #expect(watchAction(state: .ready, checking: false, serverTesting: false, domains: mixed) == .check)
        #expect(watchAction(state: .failed("Docker stopped"), checking: false, serverTesting: false, domains: zonesOnly) == .restart)
        #expect(watchAction(state: .ready, checking: true, serverTesting: false, domains: zonesOnly) == .nothing)
    }
}
