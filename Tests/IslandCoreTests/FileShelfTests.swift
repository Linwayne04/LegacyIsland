import XCTest
@testable import IslandCore

final class FileShelfTests: XCTestCase {
    func testAddDeduplicatesAndOrdersNewestFirst() {
        var shelf = FileShelfStore()
        XCTAssertTrue(shelf.isEmpty)
        let n = shelf.add(paths: ["/tmp/a.txt", "/tmp/b.png", "", "   "], now: 10)
        XCTAssertEqual(n, 2)
        XCTAssertEqual(shelf.items.map(\.name), ["b.png", "a.txt"])

        // 重複加入相同路徑會更新並移至最前，不產生重複項目。
        shelf.add(paths: ["/tmp/a.txt"], now: 20)
        XCTAssertEqual(shelf.count, 2)
        XCTAssertEqual(shelf.items.map(\.name), ["a.txt", "b.png"])
    }

    func testCapacityBoundAndRemoveClear() {
        var shelf = FileShelfStore()
        let paths = (1...20).map { "/tmp/file_\($0).dat" }
        shelf.add(paths: paths, now: 1)
        XCTAssertEqual(shelf.count, FileShelfStore.maxItems)
        XCTAssertEqual(shelf.items.first?.name, "file_20.dat")

        if let firstID = shelf.items.first?.id {
            shelf.remove(id: firstID)
            XCTAssertEqual(shelf.count, FileShelfStore.maxItems - 1)
        }
        shelf.clear()
        XCTAssertTrue(shelf.isEmpty)
    }
}
