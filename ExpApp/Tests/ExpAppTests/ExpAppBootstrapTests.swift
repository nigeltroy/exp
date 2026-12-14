import ExpCore
import XCTest
@testable import ExpApp

final class ExpAppBootstrapTests: XCTestCase {
    func testCoreLinkage() {
        XCTAssertEqual(ExpCoreInfo.moduleName, "ExpCore")
    }
}
