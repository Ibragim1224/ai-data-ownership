import Testing
@testable import AIDataOwnershipCore

// A first "smoke test" so CI has something to run.
@Test func versionIsSet() {
    #expect(!AIDataOwnershipCore.version.isEmpty)
}
