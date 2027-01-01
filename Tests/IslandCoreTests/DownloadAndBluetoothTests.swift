import XCTest
@testable import IslandCore

final class DownloadAndBluetoothTests: XCTestCase {
    func testDownloadTrackerSpeedProgressAndCompletion() {
        var tracker = DownloadTracker()
        let path = "/Users/test/Downloads/macOS.dmg.download"

        // 首次偵測進行中下載（含已知總大小 10 MB）
        let e1 = tracker.update(entries: [
            DownloadFileEntry(path: path, name: "macOS.dmg.download", sizeBytes: 1_048_576, totalBytes: 10 * 1_048_576, modifiedAgeSeconds: 1)
        ], now: 10.0)
        guard case .active(let s1) = e1 else { return XCTFail("Expected active state") }
        XCTAssertEqual(s1.displayName, "macOS.dmg")
        XCTAssertFalse(s1.isPaused)
        XCTAssertEqual(s1.progress ?? 0, 0.1, accuracy: 0.001)
        XCTAssertEqual(s1.compactStatus, "10%")

        // 2 秒後增加 4 MB -> 進度 50%、約 2.0 MB/s
        let e2 = tracker.update(entries: [
            DownloadFileEntry(path: path, name: "macOS.dmg.download", sizeBytes: 5 * 1_048_576, totalBytes: 10 * 1_048_576, modifiedAgeSeconds: 0)
        ], now: 12.0)
        guard case .active(let s2) = e2 else { return XCTFail("Expected active state") }
        XCTAssertEqual(s2.bytesPerSecond, 2.0 * 1_048_576, accuracy: 1024)
        XCTAssertEqual(s2.progress ?? 0, 0.5, accuracy: 0.001)
        XCTAssertEqual(s2.compactStatus, "50%")
        XCTAssertFalse(s2.isPaused)

        // 停滯 4 秒未增長 -> 應判定為已暫停
        let ePaused = tracker.update(entries: [
            DownloadFileEntry(path: path, name: "macOS.dmg.download", sizeBytes: 5 * 1_048_576, totalBytes: 10 * 1_048_576, modifiedAgeSeconds: 4)
        ], now: 16.0)
        guard case .active(let sPaused) = ePaused else { return XCTFail("Expected paused active state") }
        XCTAssertTrue(sPaused.isPaused)
        XCTAssertEqual(sPaused.compactStatus, "已暫停")
        XCTAssertEqual(sPaused.bytesPerSecond, 0)

        // 恢復下載（位元組再度增長）-> 立即恢復為進行中
        let eResumed = tracker.update(entries: [
            DownloadFileEntry(path: path, name: "macOS.dmg.download", sizeBytes: 7 * 1_048_576, totalBytes: 10 * 1_048_576, modifiedAgeSeconds: 0)
        ], now: 18.0)
        guard case .active(let sResumed) = eResumed else { return XCTFail("Expected resumed active state") }
        XCTAssertFalse(sResumed.isPaused)
        XCTAssertEqual(sResumed.compactStatus, "70%")

        // 下載完成：.download 消失並出現最終檔案 macOS.dmg
        let e3 = tracker.update(entries: [
            DownloadFileEntry(path: "/Users/test/Downloads/macOS.dmg", name: "macOS.dmg", sizeBytes: 10 * 1_048_576)
        ], now: 20.0)
        XCTAssertEqual(
            e3,
            .completed(displayName: "macOS.dmg", path: "/Users/test/Downloads/macOS.dmg", sizeBytes: 10 * 1_048_576)
        )

        // 下一輪回復閒置
        let e4 = tracker.update(entries: [
            DownloadFileEntry(path: "/Users/test/Downloads/macOS.dmg", name: "macOS.dmg", sizeBytes: 10 * 1_048_576)
        ], now: 22.0)
        XCTAssertEqual(e4, .idle)
    }

    func testStaleOrCancelledPartialIgnoredUntilResumed() {
        var tracker = DownloadTracker()
        let oldPath = "/Users/test/Downloads/OldAborted.dmg.download"

        // 歷史殘檔（10 天前且帶 Safari -999 錯誤碼）必須被忽略，不可顯示為下載中
        let e1 = tracker.update(entries: [
            DownloadFileEntry(path: oldPath, name: "OldAborted.dmg.download", sizeBytes: 5_000_000, totalBytes: 170_000_000, modifiedAgeSeconds: 864_000, hasDownloadError: true)
        ], now: 100.0)
        XCTAssertEqual(e1, .idle)

        // 若使用者後來點繼續下載（錯誤清除且位元組增長）-> 立即啟用追蹤
        let e2 = tracker.update(entries: [
            DownloadFileEntry(path: oldPath, name: "OldAborted.dmg.download", sizeBytes: 8_000_000, totalBytes: 170_000_000, modifiedAgeSeconds: 0, hasDownloadError: false)
        ], now: 105.0)
        guard case .active(let resumed) = e2 else { return XCTFail("Expected resumed stale download") }
        XCTAssertFalse(resumed.isPaused)
        XCTAssertEqual(resumed.displayName, "OldAborted.dmg")
    }

    func testDownloadFileEntrySuffixes() {
        XCTAssertTrue(DownloadFileEntry(path: "/a/x.download", name: "x.download", sizeBytes: 10).isPartial)
        XCTAssertEqual(DownloadFileEntry(path: "/a/x.part", name: "x.part", sizeBytes: 10).cleanedName, "x")
        XCTAssertFalse(DownloadFileEntry(path: "/a/x.zip", name: "x.zip", sizeBytes: 10).isPartial)
    }

    func testBluetoothBatteryFormatting() {
        let airpods = BluetoothBatteryInfo(deviceName: "AirPods Pro", leftPercent: 90, rightPercent: 80, casePercent: 65)
        XCTAssertEqual(airpods.detailText, "藍牙已連線 · 左 90% · 右 80% · 盒 65%")
        XCTAssertEqual(airpods.primaryProgress ?? 0, 0.85, accuracy: 0.001)

        let headphone = BluetoothBatteryInfo(deviceName: "WH-1000XM5", singlePercent: 72)
        XCTAssertEqual(headphone.detailText, "藍牙已連線 · 電量 72%")
        XCTAssertEqual(headphone.primaryProgress ?? 0, 0.72, accuracy: 0.001)

        let plain = BluetoothBatteryInfo(deviceName: "BT Speaker")
        XCTAssertEqual(plain.detailText, "藍牙音訊已連線")
        XCTAssertNil(plain.primaryProgress)
    }
}
