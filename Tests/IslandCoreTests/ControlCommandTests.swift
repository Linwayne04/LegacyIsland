import XCTest
@testable import IslandCore

final class ControlCommandTests: XCTestCase {
    func testDurationParser() {
        XCTAssertEqual(DurationParser.parse("90"), 90)
        XCTAssertEqual(DurationParser.parse("5m"), 300)
        XCTAssertEqual(DurationParser.parse("25m"), 1500)
        XCTAssertEqual(DurationParser.parse("1h30m"), 5400)
        XCTAssertEqual(DurationParser.parse("2m30s"), 150)
        XCTAssertNil(DurationParser.parse("0"))
        XCTAssertNil(DurationParser.parse("-5m"))
        XCTAssertNil(DurationParser.parse("abc"))
        XCTAssertNil(DurationParser.parse("100000"))
    }

    func testControlCommandValidationAndCodable() throws {
        let cmd = IslandControlCommand(action: .timerStart, duration: 1500, label: "番茄鐘")
        XCTAssertTrue(cmd.isValid)
        let data = try JSONEncoder().encode(cmd)
        let decoded = try JSONDecoder().decode(IslandControlCommand.self, from: data)
        XCTAssertEqual(decoded, cmd)

        XCTAssertFalse(IslandControlCommand(action: .timerStart, duration: nil).isValid)
        XCTAssertFalse(IslandControlCommand(action: .timerStart, duration: 0).isValid)
        XCTAssertFalse(IslandControlCommand(action: .timerStart, duration: 100000).isValid)
        XCTAssertTrue(IslandControlCommand(action: .toggle).isValid)
        XCTAssertTrue(IslandControlCommand(action: .timerCancel).isValid)
    }

    func testFocusAssertionParser() {
        let inactiveJSON = """
        {"data":[{"storeInvalidationRecords":[]}]}
        """.data(using: .utf8)!
        XCTAssertEqual(FocusAssertionParser.parse(inactiveJSON), .inactive)

        let dndJSON = """
        {"data":[{"storeAssertionRecords":[{"assertionDetails":{"assertionDetailsModeIdentifier":"com.apple.donotdisturb.mode.default"}}]}]}
        """.data(using: .utf8)!
        let dnd = FocusAssertionParser.parse(dndJSON)
        XCTAssertEqual(dnd?.isActive, true)
        XCTAssertEqual(dnd?.displayName, "勿擾模式")

        let workJSON = """
        {"data":[{"storeAssertionRecords":[{"assertionDetails":{"assertionDetailsModeIdentifier":"com.apple.focus.work"}}]}]}
        """.data(using: .utf8)!
        XCTAssertEqual(FocusAssertionParser.parse(workJSON)?.displayName, "工作專注")

        let dictRecordsJSON = """
        {"data":[{"storeAssertionRecords":{"uuid-1":{"assertionDetails":{"assertionDetailsModeIdentifier":"com.apple.focus.custom"}}}}]}
        """.data(using: .utf8)!
        XCTAssertEqual(
            FocusAssertionParser.parse(dictRecordsJSON, customNames: ["com.apple.focus.custom": "寫程式"])?.displayName,
            "寫程式"
        )

        XCTAssertNil(FocusAssertionParser.parse(Data("not json".utf8)))
    }

    func testBatteryAlertTrackerTransitions() {
        var tracker = BatteryAlertTracker()
        // 首次讀取只建立基準，不觸發插拔提醒。
        XCTAssertNil(tracker.update(percent: 80, ac: false))
        // 插入電源
        XCTAssertEqual(tracker.update(percent: 80, ac: true), .pluggedIn(percent: 80))
        // 維持充電不重複觸發
        XCTAssertNil(tracker.update(percent: 81, ac: true))
        // 拔除電源
        XCTAssertEqual(tracker.update(percent: 81, ac: false), .unplugged(percent: 81))
        // 掉至 20% 觸發一次低電量提醒
        XCTAssertEqual(tracker.update(percent: 20, ac: false), .lowBattery(percent: 20, critical: false))
        // 19% 不重複觸發
        XCTAssertNil(tracker.update(percent: 19, ac: false))
        // 掉至 10% 觸發嚴重低電量
        XCTAssertEqual(tracker.update(percent: 10, ac: false), .lowBattery(percent: 10, critical: true))
        // 9% 不重複觸發
        XCTAssertNil(tracker.update(percent: 9, ac: false))
        // 充電後重置門檻
        XCTAssertEqual(tracker.update(percent: 10, ac: true), .pluggedIn(percent: 10))
    }
}
