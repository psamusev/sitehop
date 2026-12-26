import Foundation
import Testing
@testable import SiteHop

/// Reading SiteHop's rules back from the arguments of a running browser.
@Suite struct BrowserRulesTests {
    private let browser = Browser.known[0]
    private let routes = [Route(domain: "video.example", port: 8888), Route(domain: "*.com", port: 8889),
                          Route(domain: "shop.video.example", port: 8890), Route(domain: "music.example", port: 8888)]

    @Test(arguments: [BrowserMode.usual, .separate], [true, false])
    func theRulesComeBackAsTheyWereGiven(mode: BrowserMode, blocking: Bool) throws {
        let arguments = browser.arguments(mode: mode, pac: try makePAC(routes: routes, blocking: blocking))
        let found = try #require(browser.launched(with: ["/Applications/Browser"] + arguments + ["--other"]))
        #expect(found == LaunchedRules(mode: mode, routes: pacOrder(routes), blocking: blocking))
    }

    @Test func aBrowserWithoutTheRulesIsNotOurs() {
        #expect(browser.launched(with: []) == nil)
        #expect(browser.launched(with: ["--restore-last-session"]) == nil)
        #expect(browser.launched(with: ["--proxy-pac-url=https://proxy.example/rules.pac"]) == nil)
        let other = "function FindProxyForURL(url, host) { return \"DIRECT\"; }"
        #expect(browser.launched(with: browser.arguments(mode: .usual, pac: other)) == nil)
    }

    @Test func theProfileOfAnotherDataFolderIsNotOurs() throws {
        let arguments = browser.arguments(mode: .usual, pac: try makePAC(routes: routes, blocking: false))
        #expect(browser.launched(with: arguments + ["--user-data-dir=/tmp/other"]) == nil)
    }

    @Test func rulesOfAnotherVersionAreOursButUnknown() throws {
        let pac = try makePAC(routes: routes, blocking: false).replacingOccurrences(of: "10000", with: "5000")
        #expect(browser.launched(with: browser.arguments(mode: .usual, pac: pac)) == LaunchedRules(mode: .usual, routes: nil, blocking: nil))
    }

    @Test func theArgumentsOfARunningProcessAreRead() throws {
        #expect(processArguments(getpid()) == CommandLine.arguments)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "read line", "", "a b"]
        let input = Pipe()
        process.standardInput = input
        try process.run()
        #expect(Array(processArguments(process.processIdentifier).suffix(4)) == ["-c", "read line", "", "a b"])
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        #expect(processArguments(process.processIdentifier).isEmpty)
    }
}
