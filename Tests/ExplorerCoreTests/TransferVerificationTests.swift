import Foundation
import Testing
@testable import ExplorerCore

@Test func transferVerificationFailureReportsExplicitlyUnsupportedPermissions() {
    let error = FileOperations.transferVerificationError(targetSupportsAccessPermissions: false)
    guard case .verificationFailedOnVolumeWithoutPOSIXPermissions = error else {
        Issue.record("An explicitly unsupported destination must provide permission capability context.")
        return
    }
}

@Test(arguments: [true, nil] as [Bool?])
func transferVerificationFailurePreservesGenericErrorForSupportedOrUnknownPermissions(support: Bool?) {
    let error = FileOperations.transferVerificationError(targetSupportsAccessPermissions: support)
    guard case .changedSinceOperation = error else {
        Issue.record("Supported or unknown destination capabilities must preserve the generic verification failure.")
        return
    }
    #expect(error.localizedDescription == "The item could not be verified and was left in place.")
}

@Test func transferVerificationDiagnosticDescribesCapabilityWithoutAssigningCause() {
    let error = FileOperations.transferVerificationError(targetSupportsAccessPermissions: false)
    #expect(error.localizedDescription == "The copied item could not be verified. The destination volume reports no support for setting or saving POSIX permissions.")
    #expect(ExplorerError.changedSinceOperation.localizedDescription == "The item could not be verified and was left in place.")
}
