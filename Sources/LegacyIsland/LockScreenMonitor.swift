#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import IslandCore

// 監控 macOS 12 鎖定畫面、螢幕保護程式、睡眠與工作階段切換狀態。
// 以 CGSessionCopyCurrentDictionary 與 ScreenSaverEngine 實際行程作為權威狀態來源，
// 搭配分散式通知與 NSWorkspace 通知即時反應，確保「螢幕保護程式隱藏、鎖定畫面顯示」。
final class LockScreenMonitor {
    private static let screenIsLockedName = Notification.Name("com.apple.screenIsLocked")
    private static let screenIsUnlockedName = Notification.Name("com.apple.screenIsUnlocked")
    private static let screenLockUIIsShownName = Notification.Name("com.apple.screenLockUIIsShown")
    private static let screenLockUIIsHiddenName = Notification.Name("com.apple.screenLockUIIsHidden")
    private static let screenSaverDidStartName = Notification.Name("com.apple.screensaver.didstart")
    private static let screenSaverDidStopName = Notification.Name("com.apple.screensaver.didstop")

    private var distributedTokens: [NSObjectProtocol] = []
    private var workspaceTokens: [NSObjectProtocol] = []
    private var screenSaverHint = false
    private var sleeping = false
    private var consoleActive = true

    private(set) var state: LockScreenSessionState
    var onChange: ((LockScreenSessionState) -> Void)?

    init() {
        let locked = Self.queryCGSessionIsLocked()
        let saver = Self.isSystemScreenSaverRunning()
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
                // 部分系統通知會比 CGSession／ScreenSaverEngine 狀態早數十毫秒到達，補一次短延遲校準。
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                    self?.recalibrate()
                }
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
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                    self?.recalibrate()
                }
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

    // 主動以系統權威狀態校準（供 Timer 定期巡檢或事件到達時呼叫）。
    func recalibrate(lockedHint: Bool? = nil, saverHint: Bool? = nil) {
        let cgLocked = Self.queryCGSessionIsLocked()
        let locked = cgLocked || (lockedHint == true && !consoleActive)

        let saverProcRunning = Self.isSystemScreenSaverRunning()
        if let hint = saverHint {
            screenSaverHint = hint
        } else if !saverProcRunning {
            screenSaverHint = false
        }
        let saverActive = saverProcRunning || screenSaverHint

        // 若系統回報螢幕已喚醒且非睡眠狀態，確認顯示器確實喚醒。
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
