import Foundation
import Testing
@testable import SiteHop

/// Editing a site in its row: the new site takes the old one's place, read as in "Add a site".
struct SiteEditTests {
    let list = ["video.example", "exmaple.com", "*.org"]

    @Test func theEditedSiteKeepsItsPlace() throws {
        #expect(try replaceSite("exmaple.com", with: "example.com", in: list) == ["video.example", "example.com", "*.org"])
    }

    @Test func aLinkBecomesItsHostAndAZoneIsAllowed() throws {
        #expect(try replaceSite("exmaple.com", with: "https://Video.Example.com/watch?v=1", in: list)
                == ["video.example", "video.example.com", "*.org"])
        #expect(try replaceSite("exmaple.com", with: ".com", in: list) == ["video.example", "*.com", "*.org"])
    }

    @Test func theSameSiteAgainChangesNothing() throws {
        #expect(try replaceSite("exmaple.com", with: " EXMAPLE.com. ", in: list) == list)
    }

    @Test func textThatIsntASiteOrIsListedIsRefused() {
        #expect(throws: SetupError.self) { try replaceSite("exmaple.com", with: "not a site", in: list) }
        #expect(throws: SetupError.self) { try replaceSite("exmaple.com", with: "video.example", in: list) }
        #expect(throws: SetupError.self) { try replaceSite("exmaple.com", with: "*.org", in: list) }
        #expect(throws: SetupError.self) { try replaceSite("gone.example", with: "new.example", in: list) }
    }
}
