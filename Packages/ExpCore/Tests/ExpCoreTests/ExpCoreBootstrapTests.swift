import XCTest
@testable import ExpCore

final class ExpCoreBootstrapTests: XCTestCase {
    func testModuleMetadata() {
        XCTAssertEqual(ExpCoreInfo.moduleName, "ExpCore")
        XCTAssertFalse(ExpCoreInfo.version.isEmpty)
    }
}
