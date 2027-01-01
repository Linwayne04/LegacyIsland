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
    // M3 MacBook Air 實測幾何：1260 × 819 點，保留區 (553, 791.5, 154, 27.5)。
    private let m3Screen = CGRect(x: 0, y: 0, width: 1260, height: 819)
    private func m3() -> IslandDisplay {
        let gap = IslandPlacement.notch(screen: m3Screen, safeTop: 27.5,
                                        left: CGRect(x: 0, y: 791.5, width: 553, height: 27.5),
                                        right: CGRect(x: 707, y: 791.5, width: 553, height: 27.5))
        return IslandDisplay(id: 5, visibleFrame: CGRect(x: 0, y: 54, width: 1260, height: 737), notch: gap)
    }
    func testNotchFromSafeArea() {
        XCTAssertEqual(m3().notch, CGRect(x: 553, y: 791.5, width: 154, height: 27.5))
        let side = CGRect(x: 0, y: 791.5, width: 553, height: 27.5)
        XCTAssertNil(IslandPlacement.notch(screen: m3Screen, safeTop: 0, left: side, right: side))
        XCTAssertNil(IslandPlacement.notch(screen: m3Screen, safeTop: 27.5, left: nil, right: nil))
        XCTAssertNil(IslandPlacement.notch(screen: m3Screen, safeTop: 27.5, left: .zero, right: .zero))
        // 左右區重疊，沒有有效缺口。
        XCTAssertNil(IslandPlacement.notch(screen: m3Screen, safeTop: 27.5, left: side, right: side))
    }
    // 閒置收進瀏海；有活動或展開時緊貼瀏海下緣，不進入選單列。
    func testNotchPlacement() {
        let d = m3(), gap = m3().notch!
        XCTAssertEqual(IslandPlacement.frame(in: d, expanded: false, hasActivity: false), CGRect(x: 553, y: 792, width: 154, height: 27))
        for expanded in [false, true] {
            let f = IslandPlacement.frame(in: d, expanded: expanded, hasActivity: true, secondaryCount: 2)!
            XCTAssertEqual(f.midX, gap.midX)
            let bodyTop = f.maxY - IslandPlacement.neckHeight
            XCTAssertGreaterThanOrEqual(bodyTop, gap.minY)
            XCTAssertLessThan(bodyTop - gap.minY, 1)
            XCTAssertEqual(f.height - IslandPlacement.neckHeight, expanded ? 138 : 32)
            XCTAssertEqual(f.width, expanded ? 324 : 250)
        }
    }
    // T450 鏡像方案的保留區偏左 19.5 點；膠囊須跟著實際保留區，而非螢幕中央。
    func testOffCenterNotchIsFollowed() {
        let gap = CGRect(x: 615, y: 780, width: 171, height: 30)
        let d = IslandDisplay(id: 6, visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 774), notch: gap)
        XCTAssertEqual(IslandPlacement.frame(in: d, expanded: false, hasActivity: true)?.midX, 700.5)
    }

    // T450 無原生瀏海：最頂居中與左側選單自動縮窄／隱藏避讓。
    func testTopCenteredPlacementAndLeftMenuAvoidance() {
        let t450 = IslandDisplay(
            id: 7,
            visibleFrame: CGRect(x: 0, y: 78, width: 1440, height: 707),
            screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 810)
        )
        // 無碰撞：完整 100 × 21（barHeight=25，上下各留 2 pt），水平置中於 720。
        let normal = IslandPlacement.topCenteredLayout(in: t450, expanded: false, hasActivity: false, leftMenuMaxX: 500)!
        XCTAssertFalse(normal.hiddenForLeftMenu)
        XCTAssertFalse(normal.compactedForLeftMenu)
        XCTAssertEqual(normal.frame, CGRect(x: 670, y: 787, width: 100, height: 21))

        // 左側選單延伸到 676（距中心 44，扣 8 pt 邊距後可用寬度 72）：自動縮窄並維持置中。
        let compact = IslandPlacement.topCenteredLayout(in: t450, expanded: false, hasActivity: false, leftMenuMaxX: 676)!
        XCTAssertFalse(compact.hiddenForLeftMenu)
        XCTAssertTrue(compact.compactedForLeftMenu)
        XCTAssertEqual(compact.frame.width, 72)
        XCTAssertEqual(compact.frame.midX, 720)

        // 左側選單延伸到 690（可用寬度 44 < 56）：自動隱藏。
        let hidden = IslandPlacement.topCenteredLayout(in: t450, expanded: false, hasActivity: false, leftMenuMaxX: 690)!
        XCTAssertTrue(hidden.hiddenForLeftMenu)

        // 音樂收合態：僅左側封面＋右側波形，依 iPhone 比例為 152 pt 寬並置中。
        let musicCompact = IslandPlacement.topCenteredLayout(in: t450, expanded: false, mode: .music, leftMenuMaxX: 500)!
        XCTAssertEqual(musicCompact.frame, CGRect(x: 644, y: 787, width: 152, height: 21))

        // 音樂展開態：316 × 128，提供足夠空間避免圓角被裁切。
        let musicExpanded = IslandPlacement.topCenteredLayout(in: t450, expanded: true, mode: .music, leftMenuMaxX: 500)!
        XCTAssertEqual(musicExpanded.frame, CGRect(x: 562, y: 680, width: 316, height: 128))

        // 計時器／下載收合態（160 pt）與展開態（316 × 112）。
        let timerCompact = IslandPlacement.topCenteredLayout(in: t450, expanded: false, mode: .timer, leftMenuMaxX: 500)!
        XCTAssertEqual(timerCompact.frame, CGRect(x: 640, y: 787, width: 160, height: 21))
        let timerExpanded = IslandPlacement.topCenteredLayout(in: t450, expanded: true, mode: .timer, leftMenuMaxX: 500)!
        XCTAssertEqual(timerExpanded.frame, CGRect(x: 562, y: 696, width: 316, height: 112))

        // 剪貼簿展開態（340 × 180）與自訂閒置寬度（120 pt）。
        let clipExpanded = IslandPlacement.topCenteredLayout(in: t450, expanded: true, mode: .clipboard, leftMenuMaxX: 500)!
        XCTAssertEqual(clipExpanded.frame, CGRect(x: 550, y: 628, width: 340, height: 180))
        let customIdle = IslandPlacement.topCenteredLayout(in: t450, expanded: false, mode: .idle, leftMenuMaxX: 500, idleWidth: 120)!
        XCTAssertEqual(customIdle.frame, CGRect(x: 660, y: 787, width: 120, height: 21))

        // 雙活動分離氣泡（186 pt）與堆疊展開（324 × 176）；檔案暫存托盤（164 pt / 340 × 152）。
        let splitCompact = IslandPlacement.topCenteredLayout(in: t450, expanded: false, mode: .splitMusicTimer, leftMenuMaxX: 500)!
        XCTAssertEqual(splitCompact.frame, CGRect(x: 627, y: 787, width: 186, height: 21))
        let splitExpanded = IslandPlacement.topCenteredLayout(in: t450, expanded: true, mode: .splitMusicTimer, leftMenuMaxX: 500)!
        XCTAssertEqual(splitExpanded.frame, CGRect(x: 558, y: 632, width: 324, height: 176))
        let shelfExpanded = IslandPlacement.topCenteredLayout(in: t450, expanded: true, mode: .shelf, leftMenuMaxX: 500)!
        XCTAssertEqual(shelfExpanded.frame, CGRect(x: 550, y: 656, width: 340, height: 152))

        // 使用者主動展開活動時仍顯示，頂邊對齊 y = 808。
        let expanded = IslandPlacement.topCenteredLayout(in: t450, expanded: true, hasActivity: true, secondaryCount: 1, leftMenuMaxX: 690)!
        XCTAssertFalse(expanded.hiddenForLeftMenu)
        XCTAssertEqual(expanded.frame.maxY, 808)
        XCTAssertEqual(expanded.frame.width, 316)
        XCTAssertEqual(expanded.frame.height, 132)
    }
}
