import XCTest
@testable import IslandCore

final class ActivityTests: XCTestCase {
    // 驗證優先級、到期後回復低優先級活動。
    func testPriorityAndExpiry() {
        var store = ActivityStore()
        XCTAssertTrue(store.submit(Activity(id: "a", kind: .agent, title: "Build", ttl: 30), now: 10))
        XCTAssertTrue(store.submit(Activity(id: "f", kind: .face, title: "Scan", ttl: 5), now: 11))
        XCTAssertEqual(store.current(now: 12)?.id, "f")
        XCTAssertEqual(store.current(now: 16)?.id, "a")
        XCTAssertNil(store.current(now: 40))
    }
    // 同類以最近更新為準，相同 ID 替換資料。
    func testUpdateAndTie() {
        var store = ActivityStore()
        XCTAssertTrue(store.submit(Activity(id: "a", kind: .agent, title: "A"), now: 0))
        XCTAssertTrue(store.submit(Activity(id: "b", kind: .agent, title: "B"), now: 0))
        XCTAssertEqual(store.current(now: 0)?.id, "b")
        XCTAssertTrue(store.submit(Activity(id: "a", kind: .agent, title: "Updated", progress: 0.5), now: 1))
        XCTAssertEqual(store.current(now: 1)?.title, "Updated")
        store.remove("a")
        XCTAssertEqual(store.current(now: 1)?.id, "b")
        store.clear(); XCTAssertNil(store.current(now: 1))
    }
    // 拒絕無效範圍、空白名稱、無限值。
    func testInvalidInput() {
        var store = ActivityStore()
        for a in [Activity(id: "", kind: .face, title: "X"), Activity(id: "a", kind: .face, title: " "), Activity(id: "a", kind: .face, title: "X", progress: 1.1), Activity(id: "a", kind: .face, title: "X", ttl: 301), Activity(id: "a", kind: .face, title: "X", progress: .nan)] {
            XCTAssertFalse(store.submit(a, now: 0))
        }
        XCTAssertNil(store.current(now: 0))
    }
    // 佇列容量上限及空間回收。
    func testBoundedQueue() {
        var store = ActivityStore()
        for i in 0..<32 { XCTAssertTrue(store.submit(Activity(id: "\(i)", kind: .agent, title: "X", ttl: 2), now: 0)) }
        XCTAssertFalse(store.submit(Activity(id: "overflow", kind: .agent, title: "X"), now: 0))
        XCTAssertTrue(store.submit(Activity(id: "0", kind: .agent, title: "Update"), now: 1))
        XCTAssertTrue(store.submit(Activity(id: "new", kind: .agent, title: "X"), now: 2))
    }
    // 檢驗事件格式可編碼並無損解碼。
    func testJSONRoundTrip() throws {
        let a = Activity(id: "x", kind: .music, title: "歌名", detail: "測試", progress: 0.3, ttl: 8)
        XCTAssertEqual(try JSONDecoder().decode(Activity.self, from: JSONEncoder().encode(a)), a)
    }
    // 同時顯示活動時，不改變認證事件優先級及 TTL 規則。
    func testSnapshotPriorityAndSecondaryExpiry() {
        var store = ActivityStore()
        XCTAssertTrue(store.submit(Activity(id: "music", kind: .music, title: "Music", ttl: 5), now: 0))
        XCTAssertTrue(store.submit(Activity(id: "agent", kind: .agent, title: "Agent", ttl: 20), now: 0))
        XCTAssertTrue(store.submit(Activity(id: "face", kind: .face, title: "Face", ttl: 10), now: 0))
        XCTAssertEqual(store.snapshot(now: 1).map(\.id), ["face", "agent", "music"])
        XCTAssertEqual(store.snapshot(now: 5).map(\.id), ["face", "agent"])
        XCTAssertEqual(store.snapshot(now: 10).map(\.id), ["agent"])
        XCTAssertTrue(store.snapshot(now: 20).isEmpty)
    }
    func testSnapshotDoesNotDuplicateUpdatedActivity() {
        var store = ActivityStore()
        XCTAssertTrue(store.submit(Activity(id: "a", kind: .agent, title: "A"), now: 0))
        XCTAssertTrue(store.submit(Activity(id: "b", kind: .agent, title: "B"), now: 0))
        XCTAssertTrue(store.submit(Activity(id: "a", kind: .agent, title: "Updated"), now: 1))
        XCTAssertEqual(store.snapshot(now: 1).map(\.title), ["Updated", "B"])
    }
}
