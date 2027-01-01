import XCTest
@testable import IslandCore

final class ClipboardAndTimerExtensionTests: XCTestCase {
    func testClipboardHistoryDeduplicationAndCapacity() {
        var store = ClipboardHistoryStore(capacity: 3)
        XCTAssertTrue(store.isEmpty)
        XCTAssertFalse(store.record("   \n  ", now: 1))
        XCTAssertTrue(store.record("https://github.com/Linwayne04/LegacyIsland", now: 2))
        XCTAssertTrue(store.entries.first?.isURL == true)

        // 重複最頂端項目不重複記錄
        XCTAssertFalse(store.record("https://github.com/Linwayne04/LegacyIsland", now: 3))

        XCTAssertTrue(store.record("第一段文字", now: 4))
        XCTAssertTrue(store.record("第二段文字", now: 5))
        XCTAssertEqual(store.entries.count, 3)

        // 超過容量自動淘汰最舊項
        XCTAssertTrue(store.record("第三段文字", now: 6))
        XCTAssertEqual(store.entries.count, 3)
        XCTAssertEqual(store.entries.map(\.preview), ["第三段文字", "第二段文字", "第一段文字"])

        // 再次複製舊項目時移至最頂端且不重複
        XCTAssertTrue(store.record("第一段文字", now: 7))
        XCTAssertEqual(store.entries.map(\.preview), ["第一段文字", "第三段文字", "第二段文字"])

        store.clear()
        XCTAssertTrue(store.isEmpty)
    }

    func testTimerExtendRunningAndPaused() {
        var t = IslandTimer(label: "番茄鐘", duration: 60, now: 100)
        XCTAssertTrue(t.isPomodoroWork)
        XCTAssertEqual(t.remaining(now: 130), 30, accuracy: 0.01)

        t.extend(by: 60, now: 130)
        XCTAssertEqual(t.remaining(now: 130), 90, accuracy: 0.01)
        XCTAssertEqual(t.totalDuration, 120, accuracy: 0.01)

        t.togglePause(now: 140)
        XCTAssertEqual(t.remaining(now: 160), 80, accuracy: 0.01)
        t.extend(by: 60, now: 160)
        XCTAssertEqual(t.remaining(now: 160), 140, accuracy: 0.01)
    }

    func testExplicitProgressOverridesMissingTotalBytes() {
        var tracker = DownloadTracker()
        let e = tracker.update(entries: [
            DownloadFileEntry(
                path: "/Users/test/Downloads/App.dmg.download",
                name: "App.dmg.download",
                sizeBytes: 2_000_000,
                totalBytes: nil,
                explicitProgress: 0.42,
                modifiedAgeSeconds: 1
            )
        ], now: 10)
        guard case .active(let state) = e else { return XCTFail("Expected active download") }
        XCTAssertEqual(state.progress ?? 0, 0.42, accuracy: 0.001)
        XCTAssertEqual(state.compactStatus, "42%")
    }
}
