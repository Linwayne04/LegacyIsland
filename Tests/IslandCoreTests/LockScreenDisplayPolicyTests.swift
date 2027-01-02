import XCTest
@testable import IslandCore

final class LockScreenDisplayPolicyTests: XCTestCase {
    func testUnlockedDesktopShowsDesktopSurface() {
        let state = LockScreenSessionState(
            isScreenLocked: false,
            isScreenSaverActive: false,
            isSleeping: false,
            isConsoleActive: true
        )
        XCTAssertEqual(LockScreenDisplayPolicy.resolve(state: state), .desktop)
    }

    func testLockScreenShowsLockSurfaceEvenWhenSessionResignedActive() {
        // 鎖定畫面期間 macOS 會同步送出 sessionDidResignActiveNotification，
        // 靈動島仍必須於鎖定畫面 Space 顯示。
        let state = LockScreenSessionState(
            isScreenLocked: true,
            isScreenSaverActive: false,
            isSleeping: false,
            isConsoleActive: false
        )
        XCTAssertEqual(LockScreenDisplayPolicy.resolve(state: state, showOnLockScreen: true), .lockScreen)
        XCTAssertEqual(LockScreenDisplayPolicy.resolve(state: state, showOnLockScreen: false), .hidden)
    }

    func testScreenSaverAlwaysHidesIslandWhetherLockedOrUnlocked() {
        let unlockedSaver = LockScreenSessionState(
            isScreenLocked: false,
            isScreenSaverActive: true,
            isSleeping: false,
            isConsoleActive: true
        )
        let lockedSaver = LockScreenSessionState(
            isScreenLocked: true,
            isScreenSaverActive: true,
            isSleeping: false,
            isConsoleActive: false
        )
        XCTAssertEqual(LockScreenDisplayPolicy.resolve(state: unlockedSaver, showOnLockScreen: true), .hidden)
        XCTAssertEqual(LockScreenDisplayPolicy.resolve(state: lockedSaver, showOnLockScreen: true), .hidden)
    }

    func testSleepingAlwaysHidesIsland() {
        let sleepingLocked = LockScreenSessionState(
            isScreenLocked: true,
            isScreenSaverActive: false,
            isSleeping: true,
            isConsoleActive: false
        )
        XCTAssertEqual(LockScreenDisplayPolicy.resolve(state: sleepingLocked, showOnLockScreen: true), .hidden)
    }

    func testFastUserSwitchHidesIslandWhenUnlockedAndInactive() {
        let switchedOut = LockScreenSessionState(
            isScreenLocked: false,
            isScreenSaverActive: false,
            isSleeping: false,
            isConsoleActive: false
        )
        XCTAssertEqual(LockScreenDisplayPolicy.resolve(state: switchedOut, showOnLockScreen: true), .hidden)
    }
}
