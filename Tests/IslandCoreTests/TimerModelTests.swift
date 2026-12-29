import XCTest
@testable import IslandCore

final class TimerModelTests: XCTestCase {
    func testCountdownAndFormatting() {
        let timer = IslandTimer(label: "番茄鐘", duration: 300, now: 100)
        XCTAssertFalse(timer.isPaused)
        XCTAssertEqual(timer.remaining(now: 100), 300, accuracy: 0.001)
        XCTAssertEqual(timer.formattedRemaining(now: 100), "5:00")
        XCTAssertEqual(timer.formattedRemaining(now: 100.2), "5:00")
        XCTAssertEqual(timer.formattedRemaining(now: 101.0), "4:59")
        XCTAssertFalse(timer.isFinished(now: 399))
        XCTAssertTrue(timer.isFinished(now: 400))
    }

    func testPauseAndResumePreservesRemaining() {
        var timer = IslandTimer(duration: 120, now: 10)
        timer.togglePause(now: 40) // 剩 90 秒
        XCTAssertTrue(timer.isPaused)
        XCTAssertEqual(timer.remaining(now: 200), 90, accuracy: 0.001)
        XCTAssertFalse(timer.isFinished(now: 200))

        timer.togglePause(now: 200) // 恢復倒數，將於 290 秒結束
        XCTAssertFalse(timer.isPaused)
        XCTAssertEqual(timer.remaining(now: 230), 60, accuracy: 0.001)
        XCTAssertEqual(timer.formattedRemaining(now: 230), "1:00")
        XCTAssertTrue(timer.isFinished(now: 290))
    }

    func testHourFormatting() {
        let timer = IslandTimer(duration: 3665, now: 0)
        XCTAssertEqual(timer.formattedRemaining(now: 0), "1:01:05")
    }
}
