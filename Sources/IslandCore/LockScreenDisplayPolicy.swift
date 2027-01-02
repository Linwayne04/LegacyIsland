import Foundation

// 系統工作階段與鎖定畫面狀態快照（純值型別，不依賴 AppKit，供跨平台單元測試驗證）。
public struct LockScreenSessionState: Equatable, Sendable {
    public let isScreenLocked: Bool
    public let isScreenSaverActive: Bool
    public let isSleeping: Bool
    public let isConsoleActive: Bool

    public init(
        isScreenLocked: Bool = false,
        isScreenSaverActive: Bool = false,
        isSleeping: Bool = false,
        isConsoleActive: Bool = true
    ) {
        self.isScreenLocked = isScreenLocked
        self.isScreenSaverActive = isScreenSaverActive
        self.isSleeping = isSleeping
        self.isConsoleActive = isConsoleActive
    }
}

// 靈動島於不同系統工作階段的顯示層級模式。
public enum IslandDisplaySurfaceMode: Equatable, Sendable {
    // 一般桌面與全螢幕 App（SkyLight Space level = 0，視窗層級 statusWindow + 1）。
    case desktop
    // 鎖定畫面（SkyLight Space level = 401，CGShieldingWindowLevel() + 2，以 CGSOrderWindow 強制合成）。
    case lockScreen
    // 隱藏（睡眠、螢幕保護程式、快速切換使用者，或使用者關閉鎖定畫面顯示）。
    case hidden
}

// 決定靈動島在桌面、鎖定畫面與螢幕保護程式間的切換規則。
public enum LockScreenDisplayPolicy {
    public static func resolve(
        state: LockScreenSessionState,
        showOnLockScreen: Bool = true
    ) -> IslandDisplaySurfaceMode {
        // 1. 系統或顯示器睡眠時一律隱藏並節電。
        if state.isSleeping {
            return .hidden
        }
        // 2. 螢幕保護程式執行時隱藏（不論是否同時鎖定）。
        if state.isScreenSaverActive {
            return .hidden
        }
        // 3. 鎖定畫面且未執行螢幕保護程式時，依設定切換至高層級鎖定畫面 Space。
        //    （鎖定當下 macOS 會同步送出 sessionDidResignActive，因此須優先於 isConsoleActive 判斷。）
        if state.isScreenLocked {
            return showOnLockScreen ? .lockScreen : .hidden
        }
        // 4. 非鎖定狀態下若 Console 工作階段已切至其他使用者，暫時隱藏。
        if !state.isConsoleActive {
            return .hidden
        }
        // 5. 一般已解鎖桌面。
        return .desktop
    }
}
