import XCTest
@testable import IXAK

final class UpdateCheckerTests: XCTestCase {
    private func isUpdate(_ result: UpdateCheckResult) -> Bool {
        if case .updateAvailable = result { return true }
        return false
    }

    private func isUpToDate(_ result: UpdateCheckResult) -> Bool {
        if case .upToDate = result { return true }
        return false
    }

    func testNewerReleaseIsOffered() {
        XCTAssertTrue(isUpdate(UpdateChecker.result(forCompareStatus: "ahead", latestSHA: "abc1234")))
        XCTAssertTrue(isUpdate(UpdateChecker.result(forCompareStatus: "diverged", latestSHA: "abc1234")))
    }

    func testOlderReleaseIsNotOffered() {
        XCTAssertTrue(isUpToDate(UpdateChecker.result(forCompareStatus: "behind", latestSHA: "abc1234")))
        XCTAssertTrue(isUpToDate(UpdateChecker.result(forCompareStatus: "identical", latestSHA: "abc1234")))
    }

    func testUnknownStatusFails() {
        let result = UpdateChecker.result(forCompareStatus: "weird", latestSHA: "abc1234")
        XCTAssertFalse(isUpdate(result) || isUpToDate(result))
    }

    func testOnlyHexCommitIDsGoIntoURL() {
        XCTAssertTrue(UpdateChecker.isCommitRef("4ffa4f0"))
        XCTAssertFalse(UpdateChecker.isCommitRef("v1.0"))
        XCTAssertFalse(UpdateChecker.isCommitRef("../x"))
        XCTAssertFalse(UpdateChecker.isCommitRef("abc"))
    }
}
