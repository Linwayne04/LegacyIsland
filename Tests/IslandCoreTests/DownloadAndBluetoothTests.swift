import XCTest
@testable import IslandCore

final class DownloadAndBluetoothTests: XCTestCase {
    func testDownloadTrackerSpeedAndCompletion() {
        var tracker = DownloadTracker()
        let path = "/Users/test/Downloads/macOS.dmg.crdownload"

        // 首次偵測進行中下載
        let e1 = tracker.update(entries: [
            DownloadFileEntry(path: path, name: "macOS.dmg.crdownload", sizeBytes: 1_048_576)
        ], now: 10.0)
        guard case .active(let s1) = e1 else {
            return XCTFail("Expected active state")
        }
        XCTAssertEqual(s1.displayName, "macOS.dmg")
        XCTAssertEqual(s1.activeCount, 1)

        // 2 秒後增加 4 MB -> 應約 2.0 MB/s
        let e2 = tracker.update(entries: [
            DownloadFileEntry(path: path, name: "macOS.dmg.crdownload", sizeBytes: 5 * 1_048_576)
        ], now: 12.0)
        guard case .active(let s2) = e2 else {
            return XCTFail("Expected active state")
        }
        XCTAssertEqual(s2.bytesPerSecond, 2.0 * 1_048_576, accuracy: 1024)
        XCTAssertEqual(s2.formattedSpeed, "2.0 MB/s")

        // 下載完成：.crdownload 消失並出現最終檔案 macOS.dmg
        let e3 = tracker.update(entries: [
            DownloadFileEntry(path: "/Users/test/Downloads/macOS.dmg", name: "macOS.dmg", sizeBytes: 10 * 1_048_576)
        ], now: 14.0)
        XCTAssertEqual(
            e3,
            .completed(displayName: "macOS.dmg", path: "/Users/test/Downloads/macOS.dmg", sizeBytes: 10 * 1_048_576)
        )

        // 下一輪回復閒置
        let e4 = tracker.update(entries: [
            DownloadFileEntry(path: "/Users/test/Downloads/macOS.dmg", name: "macOS.dmg", sizeBytes: 10 * 1_048_576)
        ], now: 16.0)
        XCTAssertEqual(e4, .idle)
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
