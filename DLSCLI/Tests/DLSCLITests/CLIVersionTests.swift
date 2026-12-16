import Testing
@testable import DLSCLIKit

@Test func versionIsAvailableInTheStandalonePackage() {
    #expect(!DLSKitCommand.version.isEmpty)
}
