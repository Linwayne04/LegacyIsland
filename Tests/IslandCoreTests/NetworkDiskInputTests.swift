import XCTest
@testable import IslandCore

final class NetworkDiskInputTests: XCTestCase {
    func testNetworkThroughputCalculationAndCounterReset() {
        var tracker = NetworkThroughputTracker()
        // 首次樣本僅建立基線
        XCTAssertEqual(tracker.update(rxBytes: 1_000_000, txBytes: 500_000, now: 10.0), .zero)

        // 2 秒後下行增加 4 MB、上行增加 512 KB -> 2.0 MB/s 與 256 KB/s
        let s1 = tracker.update(rxBytes: 1_000_000 + 4 * 1_048_576, txBytes: 500_000 + 512 * 1024, now: 12.0)
        XCTAssertEqual(s1.rxBytesPerSec, 2.0 * 1_048_576, accuracy: 16)
        XCTAssertEqual(s1.txBytesPerSec, 256.0 * 1024, accuracy: 16)
        XCTAssertEqual(s1.formattedDown, "2.0 MB/s")
        XCTAssertEqual(s1.formattedUp, "256 KB/s")

        // 若網路介面重置導致累計計數變小 -> 安全歸零不溢位
        let sReset = tracker.update(rxBytes: 100, txBytes: 50, now: 14.0)
        XCTAssertEqual(sReset.rxBytesPerSec, 0)
        XCTAssertEqual(sReset.txBytesPerSec, 0)
    }

    func testDiskStorageFormattingAndThresholds() {
        let plenty = DiskStorageSnapshot(freeBytes: 128_500_000_000, totalBytes: 500_000_000_000)
        XCTAssertEqual(plenty.formattedFree, "128 GB")
        XCTAssertFalse(plenty.isLowSpace)
        XCTAssertFalse(plenty.isCriticalSpace)

        let low = DiskStorageSnapshot(freeBytes: 8_400_000_000, totalBytes: 256_000_000_000)
        XCTAssertEqual(low.formattedFree, "8.4 GB")
        XCTAssertTrue(low.isLowSpace)
        XCTAssertFalse(low.isCriticalSpace)

        let critical = DiskStorageSnapshot(freeBytes: 3_200_000_000, totalBytes: 256_000_000_000)
        XCTAssertTrue(critical.isLowSpace)
        XCTAssertTrue(critical.isCriticalSpace)
    }

    func testInputSourceBadgeNormalization() {
        XCTAssertEqual(
            InputSourceBadge(identifier: "com.apple.keylayout.ABC", localizedName: "ABC").shortLabel,
            "ABC"
        )
        XCTAssertEqual(
            InputSourceBadge(identifier: "com.apple.inputmethod.TCIM.Zhuyin", localizedName: "注音 - 繁體").shortLabel,
            "注音"
        )
        XCTAssertEqual(
            InputSourceBadge(identifier: "com.apple.inputmethod.SCIM.ITABC", localizedName: "拼音 - 簡體").shortLabel,
            "拼音"
        )
        XCTAssertEqual(
            InputSourceBadge(identifier: "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese", localizedName: "日文").shortLabel,
            "日本語"
        )
        XCTAssertEqual(
            InputSourceBadge(identifier: "local.custom.ShiftIME", localizedName: "ShiftIME").shortLabel,
            "ShiftIME"
        )
    }

    func testBatteryTimeFormatter() {
        XCTAssertEqual(BatteryTimeFormatter.format(minutes: 205, ac: false), "剩3h25m")
        XCTAssertEqual(BatteryTimeFormatter.format(minutes: 120, ac: false), "剩2h")
        XCTAssertEqual(BatteryTimeFormatter.format(minutes: 45, ac: true), "約45m滿")
        XCTAssertNil(BatteryTimeFormatter.format(minutes: nil, ac: false))
        XCTAssertNil(BatteryTimeFormatter.format(minutes: -1, ac: false))
        XCTAssertNil(BatteryTimeFormatter.format(minutes: 0, ac: true))
    }
}
