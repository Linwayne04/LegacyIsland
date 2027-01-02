#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import IslandCore
import notify

// 監控 macOS 12 鎖定畫面、螢幕保護程式、睡眠與工作階段切換狀態。
// 以 CGSessionCopyCurrentDictionary、notifyd（screenLockUIIsShowing）與 ScreenSaverEngine 實際行程作為權威來源，
// 確保「螢幕保護程式隱藏、鎖定畫面顯示」，且喚醒時不會被殘留的螢幕保護行程或顯示器延遲喚醒誤判。
final class LockScreenMonitor {
    private static let screenIsLockedName = Notification.Name("com.apple.screenIsLocked")
    private static let screenIsUnlockedName = Notification.Name("com.apple.screenIsUnlocked")
    private static let screenLockUIIsShownName = Notification.Name("com.apple.screenLockUIIsShown")
    private static let screenLockUIIsHiddenName = Notification.Name("com.apple.screenLockUIIsHidden")
    private static let screenSaverDidStartName = Notification.Name("com.apple.screensaver.didstart")
    private static let screenSaverDidStopName = Notification.Name("com.apple.screensaver.didstop")

    private static let screenIsLockedNotifyKey = "com.apple.sessionagent.screenIsLocked"
    private static let screenLockUIIsShowingNotifyKey = "com.apple.sessionagent.screenLockUIIsShowing"

    private static let notifyLock = NSLock()
    private static var notifyTokens: [String: Int32] = [:]

    private var distributedTokens: [NSObjectProtocol] = []
    private var workspaceTokens: [NSObjectProtocol] = []
    private var screenSaverHint = false
    private var sleeping = false
    private var consoleActive = true

    private(set) var lastLockUIShowing = false
    private(set) var state: LockScreenSessionState
    var onChange: ((LockScreenSessionState) -> Void)?

    init() {
        let locked = Self.queryCGSessionIsLocked()
        let uiShown = locked ? Self.queryLockUIIsShowing() : false
        let saver = (!locked || !uiShown) && Self.isSystemScreenSaverRunning()
        self.lastLockUIShowing = uiShown
        self.screenSaverHint = saver
        self.state = LockScreenSessionState(
            isScreenLocked: locked,
            isScreenSaverActive: saver,
            isSleeping: false,
            isConsoleActive: true
        )
    }

    deinit {
        stop()
    }

    // 從 WindowServer 查詢目前 Console 工作階段是否處於鎖定狀態。
    static func queryCGSessionIsLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if let b = dict["CGSSessionScreenIsLocked"] as? Bool { return b }
        if let n = dict["CGSSessionScreenIsLocked"] as? NSNumber { return n.boolValue }
        return false
    }

    // 查詢 loginwindow 發布的 notifyd 布林鍵（與 RecognizeMe 共用相同權威通道）。
    private static func queryNotifyBool(_ name: String) -> Bool? {
        notifyLock.lock()
        let token: Int32?
        if let existing = notifyTokens[name] {
            token = existing
        } else {
            var newToken: Int32 = 0
            if notify_register_check(name, &newToken) == NOTIFY_STATUS_OK {
                notifyTokens[name] = newToken
                token = newToken
            } else {
                token = nil
            }
        }
        notifyLock.unlock()

        guard let tok = token else { return nil }
        var value: UInt64 = 0
        guard notify_get_state(tok, &value) == NOTIFY_STATUS_OK else {
            notifyLock.lock()
            if notifyTokens[name] == tok {
                _ = notify_cancel(tok)
                notifyTokens.removeValue(forKey: name)
            }
            notifyLock.unlock()
            return nil
        }
        return value != 0
    }

    // 確認 loginwindow 鎖定密碼介面是否已升起（screenLockUIIsShowing == 1）。
    // 螢幕保護程式執行中時 screenLockUIIsShowing 為 0；喚醒進入密碼畫面後立即變為 1。
    static func queryLockUIIsShowing() -> Bool {
        guard queryCGSessionIsLocked() else { return false }
        if queryNotifyBool(screenIsLockedNotifyKey) == true,
           let uiShowing = queryNotifyBool(screenLockUIIsShowingNotifyKey) {
            return uiShowing
        }
        return true
    }

    // 檢查系統內建 ScreenSaverEngine 是否正在執行。
    static func isSystemScreenSaverRunning() -> Bool {
        let bundleIDs = [
            "com.apple.ScreenSaver.Engine",
            "com.apple.ScreenSaver.Engine.legacyScreenSaver"
        ]
        for id in bundleIDs {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: id) where !app.isTerminated {
                if let path = app.bundleURL?.path, path.hasPrefix("/System/Library/") {
                    return true
                }
            }
        }
        return false
    }

    func start() {
        guard distributedTokens.isEmpty && workspaceTokens.isEmpty else { return }

        let dnc = DistributedNotificationCenter.default()
        let dncSpecs: [(Notification.Name, (LockScreenMonitor) -> Void)] = [
            (Self.screenIsLockedName, { $0.recalibrate(lockedHint: true, saverHint: nil) }),
            (Self.screenIsUnlockedName, {
                $0.consoleActive = true
                $0.recalibrate(lockedHint: false, saverHint: false)
            }),
            (Self.screenLockUIIsShownName, { $0.recalibrate(lockedHint: true, saverHint: false) }),
            (Self.screenLockUIIsHiddenName, { $0.recalibrate(lockedHint: nil, saverHint: nil) }),
            (Self.screenSaverDidStartName, { $0.recalibrate(lockedHint: nil, saverHint: true) }),
            (Self.screenSaverDidStopName, { $0.recalibrate(lockedHint: nil, saverHint: false) })
        ]
        for (name, handler) in dncSpecs {
            let token = dnc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self = self else { return }
                handler(self)
                self.scheduleFollowUpRecalibrations()
            }
            distributedTokens.append(token)
        }

        let ws = NSWorkspace.shared.notificationCenter
        let wsSpecs: [(Notification.Name, (LockScreenMonitor) -> Void)] = [
            (NSWorkspace.willSleepNotification, {
                $0.sleeping = true
                $0.recalibrate()
            }),
            (NSWorkspace.screensDidSleepNotification, {
                $0.sleeping = true
                $0.recalibrate()
            }),
            (NSWorkspace.didWakeNotification, {
                $0.sleeping = false
                $0.recalibrate()
            }),
            (NSWorkspace.screensDidWakeNotification, {
                $0.sleeping = false
                $0.recalibrate()
            }),
            (NSWorkspace.sessionDidResignActiveNotification, {
                $0.consoleActive = false
                $0.recalibrate()
            }),
            (NSWorkspace.sessionDidBecomeActiveNotification, {
                $0.consoleActive = true
                $0.recalibrate()
            })
        ]
        for (name, handler) in wsSpecs {
            let token = ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self = self else { return }
                handler(self)
                self.scheduleFollowUpRecalibrations()
            }
            workspaceTokens.append(token)
        }

        recalibrate()
    }

    func stop() {
        let dnc = DistributedNotificationCenter.default()
        for t in distributedTokens { dnc.removeObserver(t) }
        distributedTokens.removeAll()
        let ws = NSWorkspace.shared.notificationCenter
        for t in workspaceTokens { ws.removeObserver(t) }
        workspaceTokens.removeAll()
    }

    // 系統通知常比 CGSession／顯示器喚醒／ScreenSaverEngine 結束略早到達，補做三段短延遲校準。
    private func scheduleFollowUpRecalibrations() {
        for delay in [0.12, 0.45, 1.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.recalibrate()
            }
        }
    }

    // 主動以系統權威狀態校準（供 Timer 定期巡檢或事件到達時呼叫）。
    func recalibrate(lockedHint: Bool? = nil, saverHint: Bool? = nil) {
        let cgLocked = Self.queryCGSessionIsLocked()
        let locked = cgLocked || (lockedHint == true && !consoleActive)
        let uiShown = locked ? Self.queryLockUIIsShowing() : false
        lastLockUIShowing = uiShown

        let saverProcRunning = Self.isSystemScreenSaverRunning()
        if let hint = saverHint {
            screenSaverHint = hint
        } else if !saverProcRunning || uiShown {
            screenSaverHint = false
        }

        // 關鍵規則：一旦鎖定畫面密碼 UI 已升起（uiShown == true），即使 ScreenSaverEngine 尚未完全退出，
        // 也必須立即視為離開螢幕保護程式，讓靈動島於鎖定畫面立刻顯示。
        let saverActive: Bool
        if locked && uiShown {
            saverActive = false
        } else {
            saverActive = saverProcRunning || screenSaverHint
        }

        let displayAsleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        let effectiveSleeping = sleeping || displayAsleep

        let next = LockScreenSessionState(
            isScreenLocked: locked,
            isScreenSaverActive: saverActive,
            isSleeping: effectiveSleeping,
            isConsoleActive: consoleActive
        )
        if next != state {
            state = next
            onChange?(next)
        }
    }
}
#endif
