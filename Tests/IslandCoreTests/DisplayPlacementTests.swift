// 舊版 macOS SDK 須明確匯入 CoreGraphics；Linux 使用 Foundation 的幾何實作。
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import IslandCore

final class DisplayPlacementTests: XCTestCase {
    let primary = IslandDisplay(id: 1, visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1050))
    let external = IslandDisplay(id: 2, visibleFrame: CGRect(x: -1440, y: 150, width: 1440, height: 850))
    // 主要顯示器有效時，上一個顯示器不能覆蓋系統設定。
    func testPrimaryOverridesPreviousDisplay() {
        XCTAssertEqual(IslandPlacement.select([primary, external], preferred: 2, main: 1), primary)
    }
    func testPrimaryChangeMigratesEvenWhenOldDisplayConnected() {
        XCTAssertEqual(IslandPlacement.select([primary, external], preferred: 1, main: 2), external)
    }
    func testTransientMissingPrimaryKeepsPrevious() {
        XCTAssertEqual(IslandPlacement.select([primary, external], preferred: 2, main: 99), external)
        XCTAssertEqual(IslandPlacement.select([primary, external], preferred: 2, main: 1), primary)
    }
    func testSecondaryActivityHeightBounded() {
        let one = IslandPlacement.frame(in: primary, expanded: true, hasActivity: true, secondaryCount: 1)
        let many = IslandPlacement.frame(in: primary, expanded: true, hasActivity: true, secondaryCount: 31)
        XCTAssertEqual(one?.height, 114)
        XCTAssertEqual(many?.height, 138)
        XCTAssertEqual(IslandPlacement.frame(in: primary, expanded: false, hasActivity: true, secondaryCount: 31)?.height, 32)
    }
    func testDisconnectFallsBack() {
        XCTAssertEqual(IslandPlacement.select([primary], preferred: 2, main: 1), primary)
        XCTAssertEqual(IslandPlacement.select([external], preferred: 1, main: 1), external)
    }
    func testNoDisplayAndInvalid() {
        let invalid = IslandDisplay(id: 3, visibleFrame: .zero)
        XCTAssertNil(IslandPlacement.select([invalid], preferred: 3, main: 3))
        XCTAssertNil(IslandPlacement.select([], preferred: nil, main: nil))
        XCTAssertNil(IslandPlacement.frame(in: invalid, expanded: false, hasActivity: false))
    }
    func testExternalNegativeCoordinates() {
        XCTAssertEqual(IslandPlacement.frame(in: external, expanded: false, hasActivity: true), CGRect(x: -845, y: 963, width: 250, height: 32))
    }
    func testExpandedAndIdle() {
        XCTAssertEqual(IslandPlacement.frame(in: primary, expanded: true, hasActivity: false), CGRect(x: 810, y: 955, width: 300, height: 90))
        XCTAssertEqual(IslandPlacement.frame(in: primary, expanded: false, hasActivity: false), CGRect(x: 905, y: 1013, width: 110, height: 32))
    }
    func testSmallDisplayClamps() {
        let tiny = IslandDisplay(id: 4, visibleFrame: CGRect(x: -100, y: -200, width: 80, height: 40))
        XCTAssertEqual(IslandPlacement.frame(in: tiny, expanded: true, hasActivity: true), tiny.visibleFrame)
    }
}
