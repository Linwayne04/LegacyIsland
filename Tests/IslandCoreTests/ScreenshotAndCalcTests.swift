import XCTest
@testable import IslandCore

final class ScreenshotAndCalcTests: XCTestCase {
    func testScreenshotTrackerIgnoresBaselineAndDetectsNewCapture() {
        var tracker = ScreenshotTracker()
        let oldShot = ScreenshotFileEntry(path: "/Desktop/截圖 2026-12-01.png", name: "截圖 2026-12-01.png", sizeBytes: 120_000, modifiedAgeSeconds: 86_400)
        let normalDoc = ScreenshotFileEntry(path: "/Desktop/notes.txt", name: "notes.txt", sizeBytes: 512, modifiedAgeSeconds: 1)

        // 啟動基線不觸發
        XCTAssertNil(tracker.update(entries: [oldShot, normalDoc]))

        // 新的一般圖片（無截圖前綴且無 kMDItemIsScreenCapture）不誤觸
        let regularPhoto = ScreenshotFileEntry(path: "/Desktop/IMG_001.png", name: "IMG_001.png", sizeBytes: 250_000, modifiedAgeSeconds: 0)
        XCTAssertNil(tracker.update(entries: [oldShot, normalDoc, regularPhoto]))

        // 新原生截圖（中文前綴或英文前綴／metadata）立即觸發一次
        let newShot = ScreenshotFileEntry(path: "/Desktop/Screenshot 2027-01-02 at 05.50.00.png", name: "Screenshot 2027-01-02 at 05.50.00.png", sizeBytes: 340_000, modifiedAgeSeconds: 0, isScreenCaptureMetadata: true)
        XCTAssertEqual(tracker.update(entries: [oldShot, normalDoc, regularPhoto, newShot]), newShot)

        // 下一輪不重複觸發
        XCTAssertNil(tracker.update(entries: [oldShot, normalDoc, regularPhoto, newShot]))
    }

    func testQuickExpressionEvaluatorArithmeticAndUnits() {
        XCTAssertEqual(QuickExpressionEvaluator.evaluate("(1440 - 176) / 2")?.formatted, "632")
        XCTAssertEqual(QuickExpressionEvaluator.evaluate("250 * 15%")?.formatted, "37.5")
        XCTAssertEqual(QuickExpressionEvaluator.evaluate("2^10")?.formatted, "1024")
        XCTAssertEqual(QuickExpressionEvaluator.evaluate("100 c to f")?.formatted, "212 °F")
        XCTAssertEqual(QuickExpressionEvaluator.evaluate("2.5 gb to mb")?.formatted, "2560 MB")
        XCTAssertEqual(QuickExpressionEvaluator.evaluate("16 px to pt")?.formatted, "12 pt")

        // 普通文字或純數字不應誤判為算式；除以零安全回傳 nil
        XCTAssertNil(QuickExpressionEvaluator.evaluate("2027"))
        XCTAssertNil(QuickExpressionEvaluator.evaluate("買牛奶與咖啡"))
        XCTAssertNil(QuickExpressionEvaluator.evaluate("10 / 0"))

        // 多行便條僅計算最後一行非空行
        let note = "專案待辦\n320 * 2 + 16\n"
        XCTAssertEqual(QuickExpressionEvaluator.evaluateLastLine(of: note)?.formatted, "656")
    }

    func testClipboardPinningPersistsThroughClear() {
        var store = ClipboardHistoryStore(capacity: 3)
        store.record("alpha", now: 1)
        store.record("beta", now: 2)
        store.record("gamma", now: 3)
        let alphaID = store.entries.first(where: { $0.text == "alpha" })!.id
        store.togglePin(id: alphaID)

        // 釘選項目移至頂端
        XCTAssertEqual(store.entries.first?.text, "alpha")
        XCTAssertTrue(store.entries.first?.isPinned == true)

        // 新增第 4 項時，優先淘汰未釘選的最舊項目，保留釘選的 alpha
        store.record("delta", now: 4)
        XCTAssertEqual(store.entries.count, 3)
        XCTAssertEqual(store.entries.first?.text, "alpha")

        // 清除未釘選項目後仍保留 alpha
        store.clear(keepPinned: true)
        XCTAssertEqual(store.entries.map(\.text), ["alpha"])

        // 再次清除則清空全部
        store.clear(keepPinned: true)
        XCTAssertTrue(store.isEmpty)
    }

    func testScreenshotPlacementAndNewCommands() {
        let display = IslandDisplay(
            id: 1,
            visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 785),
            screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 810),
            notch: nil
        )
        let expanded = IslandPlacement.topCenteredLayout(in: display, expanded: true, mode: .screenshot)
        XCTAssertEqual(expanded?.frame.width, 340)
        XCTAssertEqual(expanded?.frame.height, 128)
        XCTAssertTrue(IslandControlCommand(action: .toggleClipboard).isValid)
        XCTAssertTrue(IslandControlCommand(action: .toggleKeepAwake).isValid)
    }
}
