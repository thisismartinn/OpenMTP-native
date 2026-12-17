import XCTest
import MTPDomain

final class NavigationHistoryTests: XCTestCase {
    func testPushBackForwardAndBranchTruncation() {
        var history = NavigationHistory()
        XCTAssertEqual(history.currentPath, "/")
        XCTAssertFalse(history.canGoBack)
        XCTAssertFalse(history.canGoForward)

        history.commitPush("/DCIM")
        history.commitPush("/DCIM/100ANDRO")
        XCTAssertEqual(history.currentPath, "/DCIM/100ANDRO")
        XCTAssertTrue(history.canGoBack)
        XCTAssertFalse(history.canGoForward)
        XCTAssertEqual(history.backTarget, "/DCIM")

        XCTAssertEqual(history.commitBack(), "/DCIM")
        XCTAssertTrue(history.canGoBack)
        XCTAssertTrue(history.canGoForward)
        XCTAssertEqual(history.forwardTarget, "/DCIM/100ANDRO")

        // Pushing a new path truncates forward history.
        history.commitPush("/Pictures")
        XCTAssertEqual(history.currentPath, "/Pictures")
        XCTAssertFalse(history.canGoForward)
        XCTAssertEqual(history.commitBack(), "/DCIM")
        XCTAssertEqual(history.commitForward(), "/Pictures")

        // Pushing current path is a no-op.
        history.commitPush("/Pictures/")
        XCTAssertEqual(history.entries, ["/", "/DCIM", "/Pictures"])
    }

    func testPathNormalizationAndComponents() {
        XCTAssertEqual(NavigationHistory.normalizePath(""), "/")
        XCTAssertEqual(NavigationHistory.normalizePath("   /   "), "/")
        XCTAssertEqual(NavigationHistory.normalizePath("DCIM/100ANDRO/"), "/DCIM/100ANDRO")
        XCTAssertEqual(NavigationHistory.normalizePath("//DCIM/./100ANDRO/../Camera"), "/DCIM/Camera")
        XCTAssertEqual(NavigationHistory.normalizePath("/../../.."), "/")

        XCTAssertNil(NavigationHistory.parentPath(of: "/"))
        XCTAssertEqual(NavigationHistory.parentPath(of: "/DCIM"), "/")
        XCTAssertEqual(NavigationHistory.parentPath(of: "/DCIM/100ANDRO"), "/DCIM")

        let comps = NavigationHistory.pathComponents(of: "/DCIM/100ANDRO")
        XCTAssertEqual(comps.count, 2)
        XCTAssertEqual(comps[0].name, "DCIM")
        XCTAssertEqual(comps[0].fullPath, "/DCIM")
        XCTAssertEqual(comps[1].name, "100ANDRO")
        XCTAssertEqual(comps[1].fullPath, "/DCIM/100ANDRO")
        XCTAssertTrue(NavigationHistory.pathComponents(of: "/").isEmpty)
    }
}
