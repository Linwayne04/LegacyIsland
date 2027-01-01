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

    func testDuplicateRenameAndSafariAutoUnzipCompletion() {
        var tracker = DownloadTracker()
        let existing = DownloadFileEntry(path: "/dl/App.dmg", name: "App.dmg", sizeBytes: 5_000_000, modifiedAgeSeconds: 3600)

        // 啟動基線含既有檔案 App.dmg -> 不得誤報完成
        XCTAssertEqual(tracker.update(entries: [existing], now: 1.0), .idle)

        // 重新下載同名檔：Safari 先建立 App.dmg.download，完成後自動改名為 App 2.dmg
        let partial = DownloadFileEntry(path: "/dl/App.dmg.download", name: "App.dmg.download", sizeBytes: 2_500_000, totalBytes: 5_000_000, modifiedAgeSeconds: 0)
        guard case .active = tracker.update(entries: [existing, partial], now: 2.0) else {
            return XCTFail("Expected active state for duplicate download")
        }
        let renamed = DownloadFileEntry(path: "/dl/App 2.dmg", name: "App 2.dmg", sizeBytes: 5_000_000, modifiedAgeSeconds: 0)
        XCTAssertEqual(
            tracker.update(entries: [existing, renamed], now: 3.0),
            .completed(displayName: "App 2.dmg", path: "/dl/App 2.dmg", sizeBytes: 5_000_000)
        )

        // Safari 自動解壓縮：Bundle.zip.download 消失後隔 1 秒才出現解壓出的資料夾 Bundle/（sizeBytes=0）
        let zipPartial = DownloadFileEntry(path: "/dl/Bundle.zip.download", name: "Bundle.zip.download", sizeBytes: 4_200_000, totalBytes: 4_200_000, modifiedAgeSeconds: 0)
        guard case .active = tracker.update(entries: [existing, renamed, zipPartial], now: 10.0) else {
            return XCTFail("Expected active state for zip download")
        }
        // 中間一拍暫存檔已消失、解壓資料夾尚未寫出 -> 進入寬限期且保持高頻監控
        XCTAssertEqual(tracker.update(entries: [existing, renamed], now: 10.5), .idle)
        XCTAssertTrue(tracker.isMonitoringPendingCompletion)

        // 下一拍解壓資料夾出現 -> 正確回報完成並沿用先前已下載位元組大小
        let unzippedDir = DownloadFileEntry(path: "/dl/Bundle", name: "Bundle", sizeBytes: 0, modifiedAgeSeconds: 0, isDirectory: true)
        XCTAssertEqual(
            tracker.update(entries: [existing, renamed, unzippedDir], now: 11.0),
            .completed(displayName: "Bundle", path: "/dl/Bundle", sizeBytes: 4_200_000)
        )
        XCTAssertFalse(tracker.isMonitoringPendingCompletion)
    }

    func testChromiumUnconfirmedRenameAndCancelledDownload() {
        var tracker = DownloadTracker()
        XCTAssertEqual(tracker.update(entries: [], now: 1.0), .idle)

        // Chrome Unconfirmed 暫存檔完成後改名為真實檔名
        let crPartial = DownloadFileEntry(path: "/dl/Unconfirmed 839201.crdownload", name: "Unconfirmed 839201.crdownload", sizeBytes: 1_500_000, modifiedAgeSeconds: 0)
        guard case .active = tracker.update(entries: [crPartial], now: 2.0) else {
            return XCTFail("Expected active state for Chrome download")
        }
        let realFile = DownloadFileEntry(path: "/dl/Installer-v2.pkg", name: "Installer-v2.pkg", sizeBytes: 3_000_000, modifiedAgeSeconds: 0)
        XCTAssertEqual(
            tracker.update(entries: [realFile], now: 3.0),
            .completed(displayName: "Installer-v2.pkg", path: "/dl/Installer-v2.pkg", sizeBytes: 3_000_000)
        )

        // 使用者取消下載：暫存檔刪除且無任何新檔案出現，超過寬限期後靜默回到閒置（絕不誤報完成）
        let cancelPartial = DownloadFileEntry(path: "/dl/CancelMe.dmg.download", name: "CancelMe.dmg.download", sizeBytes: 800_000, totalBytes: 9_000_000, modifiedAgeSeconds: 0)
        guard case .active = tracker.update(entries: [realFile, cancelPartial], now: 10.0) else {
            return XCTFail("Expected active state before cancel")
        }
        XCTAssertEqual(tracker.update(entries: [realFile], now: 11.0), .idle)
        XCTAssertEqual(tracker.update(entries: [realFile], now: 15.0), .idle)
        XCTAssertFalse(tracker.isMonitoringPendingCompletion)
    }

    func testUltraFastDownloadAndDirectProgressTransferCompletion() {
        var tracker = DownloadTracker()
        let oldFile = DownloadFileEntry(path: "/dl/Existing.pdf", name: "Existing.pdf", sizeBytes: 200_000, modifiedAgeSeconds: 9999)
        XCTAssertEqual(tracker.update(entries: [oldFile], now: 1.0), .idle)

        // 極快下載（< 0.5 秒完成，從未看到 .download 暫存檔）-> 仍應顯示完成
        let quickPDF = DownloadFileEntry(path: "/dl/Report.pdf", name: "Report.pdf", sizeBytes: 350_000, modifiedAgeSeconds: 0, hasQuarantine: true)
        XCTAssertEqual(
            tracker.update(entries: [oldFile, quickPDF], now: 1.5),
            .completed(displayName: "Report.pdf", path: "/dl/Report.pdf", sizeBytes: 350_000)
        )

        // 非暫存檔但帶有 NSProgress / xattr 進行中標記（例如 AirDrop 接收）-> 先顯示進度，完成後顯示完成
        let airDropActive = DownloadFileEntry(path: "/dl/Photo.heic", name: "Photo.heic", sizeBytes: 1_200_000, totalBytes: 2_400_000, explicitProgress: 0.5, modifiedAgeSeconds: 0, isActiveTransfer: true)
        guard case .active(let state) = tracker.update(entries: [oldFile, quickPDF, airDropActive], now: 5.0) else {
            return XCTFail("Expected active state for AirDrop transfer")
        }
        XCTAssertEqual(state.compactStatus, "50%")

        let airDropDone = DownloadFileEntry(path: "/dl/Photo.heic", name: "Photo.heic", sizeBytes: 2_400_000, explicitProgress: 1.0, modifiedAgeSeconds: 0, isActiveTransfer: false, hasQuarantine: true)
        XCTAssertEqual(
            tracker.update(entries: [oldFile, quickPDF, airDropDone], now: 6.0),
            .completed(displayName: "Photo.heic", path: "/dl/Photo.heic", sizeBytes: 2_400_000)
        )
    }

    func testMojibakeZipExtractedWithOldMtimeAndInstantExplicitPause() {
        var tracker = DownloadTracker()
        XCTAssertEqual(tracker.update(entries: [], now: 1.0), .idle)

        // 模擬真實 Safari 案例：亂碼 .zip.download 進行中，點擊暫停立刻反映（不需等 3.5 秒）
        let partialPath = "/dl/mojibake.zip.download"
        let p1 = DownloadFileEntry(path: partialPath, name: "mojibake.zip.download", sizeBytes: 1_000_000, totalBytes: 5_900_000, modifiedAgeSeconds: 0)
        guard case .active(let s1) = tracker.update(entries: [p1], now: 2.0) else {
            return XCTFail("Expected active")
        }
        XCTAssertFalse(s1.isPaused)

        let pPaused = DownloadFileEntry(path: partialPath, name: "mojibake.zip.download", sizeBytes: 1_000_000, totalBytes: 5_900_000, modifiedAgeSeconds: 0, hasDownloadError: true, isExplicitlyPaused: true)
        guard case .active(let sPaused) = tracker.update(entries: [pPaused], now: 2.5) else {
            return XCTFail("Expected immediate paused state")
        }
        XCTAssertTrue(sPaused.isPaused)

        // 恢復並完成，Safari 自動解壓成不同檔名且保留 4 年前壓縮檔內 mtime 的 .exe
        let pResumed = DownloadFileEntry(path: partialPath, name: "mojibake.zip.download", sizeBytes: 5_900_000, totalBytes: 5_900_000, modifiedAgeSeconds: 0)
        guard case .active = tracker.update(entries: [pResumed], now: 3.0) else {
            return XCTFail("Expected resumed")
        }
        let extractedExe = DownloadFileEntry(path: "/dl/Driver.exe", name: "Driver.exe", sizeBytes: 6_692_517, modifiedAgeSeconds: 140_000_000, hasQuarantine: true)
        XCTAssertEqual(
            tracker.update(entries: [extractedExe], now: 3.5),
            .completed(displayName: "Driver.exe", path: "/dl/Driver.exe", sizeBytes: 6_692_517)
        )
        // 若下一拍對同檔案誤帶殘留 isActiveTransfer，防抖機制不得覆蓋完成狀態
        let lingering = DownloadFileEntry(path: "/dl/Driver.exe", name: "Driver.exe", sizeBytes: 6_692_517, explicitProgress: 0.99, modifiedAgeSeconds: 0, isActiveTransfer: true)
        XCTAssertEqual(tracker.update(entries: [lingering], now: 4.0), .idle)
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
