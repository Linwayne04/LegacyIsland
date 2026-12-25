import XCTest
@testable import IslandCore
final class FaceEventTests: XCTestCase {
    // 所有狀態共用固定 ID，候選匹配不授予任何認證權限。
    func testCandidateDisplayOnly() {
        let event = FaceEvent(phase: .candidate)
        XCTAssertEqual(event.activity?.id, "face:external")
        XCTAssertEqual(event.activity?.title, "候選人臉匹配")
        XCTAssertTrue(event.activity?.detail.contains("不代表系統認證") == true)
    }
    // 停止事件應撤除活動，不保留最後的辨識結果。
    func testStopped() { XCTAssertNil(FaceEvent(phase: .stopped).activity) }
    func testInvalidProgress() { XCTAssertFalse(FaceEvent(phase: .scanning, progress: 1.1).isValid) }
    func testVersionAndUnknownPhase() throws {
        let wrong = try JSONDecoder().decode(FaceEvent.self, from: Data(#"{"version":2,"phase":"scanning"}"#.utf8))
        XCTAssertFalse(wrong.isValid)
        XCTAssertThrowsError(try JSONDecoder().decode(FaceEvent.self, from: Data(#"{"version":1,"phase":"unlock"}"#.utf8)))
    }
    func testPriorityAndCleanup() {
        var store = ActivityStore()
        XCTAssertTrue(store.submit(Activity(id: "music", kind: .music, title: "Music"), now: 0))
        XCTAssertTrue(store.submit(FaceEvent(phase: .scanning).activity!, now: 1))
        XCTAssertEqual(store.current(now: 1)?.id, "face:external")
        store.remove("face:external")
        XCTAssertEqual(store.current(now: 1)?.id, "music")
    }
}
