import Testing
@testable import SiteHop

/// The names of server tests' projects, by which a cleanup finds the profile and the lock of a test.
@Suite struct ServerTestTests {
    @Test func aTestsProjectLeadsBackToItsTunnel() {
        let project = composeProject("Germany")
        let parts = testProjectParts(testProject(project, 3))
        #expect(parts?.project == project)
        #expect(parts?.number == 3)
    }

    @Test func otherProjectsAreNoTests() {
        for name in [composeProject("Germany"), "sitehop-my-test-abc123", "sitehop-a-test-", "sitehop-a-test-0", "sitehop-a-test-01", "sitehop-a-test--1"] {
            #expect(testProjectParts(name) == nil)
        }
    }

    @Test func aFreePortIsALoopbackPortAboveTheTunnels() throws {
        #expect(try freeLoopbackPort() > 1024)
    }
}
