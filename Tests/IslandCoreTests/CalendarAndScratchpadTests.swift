import XCTest
@testable import IslandCore

final class CalendarAndScratchpadTests: XCTestCase {
    func testMeetingLinkExtractionAcrossProviders() {
        XCTAssertEqual(
            MeetingLinkExtractor.extract(
                url: nil,
                location: "會議室 A",
                notes: "請點擊加入：https://meet.google.com/abc-defg-hij，謝謝。"
            ),
            "https://meet.google.com/abc-defg-hij"
        )
        XCTAssertEqual(
            MeetingLinkExtractor.extract(
                url: "https://us06web.zoom.us/j/1234567890",
                location: nil,
                notes: nil
            ),
            "https://us06web.zoom.us/j/1234567890"
        )
        XCTAssertEqual(
            MeetingLinkExtractor.extract(
                url: nil,
                location: "<https://teams.microsoft.com/l/meetup-join/xyz>",
                notes: nil
            ),
            "https://teams.microsoft.com/l/meetup-join/xyz"
        )
        XCTAssertNil(
            MeetingLinkExtractor.extract(url: "https://example.com/docs", location: "辦公室", notes: "無連結")
        )
    }

    func testUpcomingMeetingCountdownStates() {
        let start: TimeInterval = 1_000_000
        let end = start + 1800
        let m = UpcomingMeeting(
            id: "ev-1",
            title: "每週同步會議",
            calendarName: "工作",
            startDate: start,
            endDate: end,
            meetingURL: "https://meet.google.com/aaa-bbbb-ccc"
        )

        // 20 分鐘前尚未進入 15 分鐘提醒視窗
        XCTAssertFalse(m.isImminent(now: start - 20 * 60))
        // 8 分鐘前進入提醒視窗
        XCTAssertTrue(m.isImminent(now: start - 8 * 60))
        XCTAssertEqual(m.compactStatus(now: start - 8 * 60), "8分後")
        XCTAssertEqual(m.detailText(now: start - 8 * 60), "8 分鐘後開始 · 工作")

        // 30 秒前顯示即將開始
        XCTAssertEqual(m.compactStatus(now: start - 30), "即將開始")

        // 進行中（開始 10 分鐘後、剩餘 20 分鐘）
        XCTAssertTrue(m.isOngoing(now: start + 600))
        XCTAssertEqual(m.compactStatus(now: start + 600), "進行中")
        XCTAssertEqual(m.detailText(now: start + 600), "進行中 · 剩餘 20 分鐘 · 工作")

        // 已結束不再顯示
        XCTAssertFalse(m.isImminent(now: end + 1))
    }

    func testScratchpadStoreLimitsAndStats() {
        var store = ScratchpadStore()
        XCTAssertFalse(store.hasContent)
        XCTAssertEqual(store.lineCount, 0)

        store.update("第一行\n第二行")
        XCTAssertTrue(store.hasContent)
        XCTAssertEqual(store.lineCount, 2)
        XCTAssertEqual(store.characterCount, 7)

        let huge = String(repeating: "A", count: ScratchpadStore.maxLength + 200)
        store.update(huge)
        XCTAssertEqual(store.characterCount, ScratchpadStore.maxLength)

        store.clear()
        XCTAssertFalse(store.hasContent)
    }

    func testMeetingAndScratchpadPlacementGeometry() {
        let display = IslandDisplay(
            id: 1,
            visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 785),
            screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 810),
            notch: nil
        )
        let noteExpanded = IslandPlacement.topCenteredLayout(in: display, expanded: true, mode: .scratchpad)
        XCTAssertEqual(noteExpanded?.frame.width, 340)
        XCTAssertEqual(noteExpanded?.frame.height, 176)

        let meetingCompact = IslandPlacement.topCenteredLayout(in: display, expanded: false, mode: .meeting)
        XCTAssertEqual(meetingCompact?.frame.width, 172)
    }
}
