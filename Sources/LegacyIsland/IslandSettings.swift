#if os(macOS)
import Combine
import Darwin
import Foundation

// 計時器結束鈴聲選項（優先對應 macOS 內建 ToneLibrary / System Sounds）。
enum AlarmTone: String, CaseIterable, Identifiable {
    case radar
    case beacon
    case glass
    case silent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .radar: return "雷達（Radar，預設）"
        case .beacon: return "信標（Beacon）"
        case .glass: return "玻璃（Glass）"
        case .silent: return "靜音（僅視覺提示）"
        }
    }

    var soundPaths: [String] {
        switch self {
        case .radar:
            return [
                "/System/Library/PrivateFrameworks/ToneLibrary.framework/Versions/A/Resources/Ringtones/Radar.m4r",
                "/System/Library/Sounds/Glass.aiff"
            ]
        case .beacon:
            return [
                "/System/Library/PrivateFrameworks/ToneLibrary.framework/Versions/A/Resources/Ringtones/Beacon.m4r",
                "/System/Library/Sounds/Glass.aiff"
            ]
        case .glass:
            return ["/System/Library/Sounds/Glass.aiff"]
        case .silent:
            return []
        }
    }
}

// 登入時自動啟動管理（使用標準使用者層級 LaunchAgent，不修改任何系統目錄）。
final class LaunchAtLoginManager {
    private static let label = "com.legacyisland.app"

    private static var plistURL: URL {
        let baseHome: String
        if geteuid() == 0, let console = consoleUserHome() {
            baseHome = console
        } else {
            baseHome = NSHomeDirectory()
        }
        return URL(fileURLWithPath: baseHome)
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    private static func consoleUserHome() -> String? {
        var st = stat()
        guard stat("/dev/console", &st) == 0,
              let pw = getpwuid(st.st_uid),
              let dir = pw.pointee.pw_dir else { return nil }
        return String(cString: dir)
    }

    var isEnabled: Bool {
        FileManager.default.fileExists(atPath: Self.plistURL.path)
    }

    @discardableResult
    func setEnabled(_ enabled: Bool) -> Bool {
        let fm = FileManager.default
        let url = Self.plistURL
        if !enabled {
            if fm.fileExists(atPath: url.path) {
                try? fm.removeItem(at: url)
            }
            return !fm.fileExists(atPath: url.path)
        }
        let execPath = Bundle.main.executablePath ?? CommandLine.arguments[0]
        let dict: [String: Any] = [
            "Label": Self.label,
            "ProgramArguments": [execPath],
            "RunAtLoad": true,
            "KeepAlive": false,
            "ProcessType": "Interactive"
        ]
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

// 持久偏好設定（UserDefaults + ObservableObject），供狀態選單與偏好設定視窗即時雙向同步。
final class IslandSettings: ObservableObject {
    private let defaults = UserDefaults.standard
    private enum Key {
        static let topMenuBarMode = "LegacyIsland.TopMenuBarMode"
        static let autoRecollapse = "LegacyIsland.AutoRecollapseRightBar"
        static let autoRecollapseDelay = "LegacyIsland.AutoRecollapseDelay"
        static let alarmTone = "LegacyIsland.AlarmTone"
        static let showAudioAlerts = "LegacyIsland.ShowAudioAlerts"
        static let showBrightnessAlerts = "LegacyIsland.ShowBrightnessAlerts"
        static let showBatteryAlerts = "LegacyIsland.ShowBatteryAlerts"
        static let showWiFiAlerts = "LegacyIsland.ShowWiFiAlerts"
        static let showFocusAlerts = "LegacyIsland.ShowFocusAlerts"
        static let showUnlockAlerts = "LegacyIsland.ShowUnlockAlerts"
        static let showScreenRecording = "LegacyIsland.ShowScreenRecording"
        static let showDownloadAlerts = "LegacyIsland.ShowDownloadAlerts"
        static let showVolumeMountAlerts = "LegacyIsland.ShowVolumeMountAlerts"
        static let showConnectivityAlerts = "LegacyIsland.ShowConnectivityAlerts"
        static let enableGlobalHotkeys = "LegacyIsland.EnableGlobalHotkeys"
        static let clickOutsideToCollapse = "LegacyIsland.ClickOutsideToCollapse"
        static let hoverToPeek = "LegacyIsland.HoverToPeek"
        static let idleCapsuleWidth = "LegacyIsland.IdleCapsuleWidth"
        static let enableClipboardHistory = "LegacyIsland.EnableClipboardHistory"
        static let showIdleDashboard = "LegacyIsland.ShowIdleDashboard"
        static let showCalendarAlerts = "LegacyIsland.ShowCalendarAlerts"
        static let showInputSourceHUD = "LegacyIsland.ShowInputSourceHUD"
        static let showCapsLockHUD = "LegacyIsland.ShowCapsLockHUD"
        static let showLowDiskAlert = "LegacyIsland.ShowLowDiskAlert"
        static let showScreenshotAlerts = "LegacyIsland.ShowScreenshotAlerts"
        static let hideIdleInFullScreen = "LegacyIsland.HideIdleInFullScreen"
        static let showOnLockScreen = "LegacyIsland.ShowOnLockScreen"
    }

    var onChange: (() -> Void)?

    private func notifyChanged() {
        objectWillChange.send()
        onChange?()
    }

    var topMenuBarMode: Bool {
        get { defaults.object(forKey: Key.topMenuBarMode) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.topMenuBarMode); notifyChanged() }
    }

    var autoRecollapseRightBar: Bool {
        get { defaults.object(forKey: Key.autoRecollapse) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.autoRecollapse); notifyChanged() }
    }

    var autoRecollapseDelay: Double {
        get {
            let v = defaults.object(forKey: Key.autoRecollapseDelay) as? Double ?? 8.0
            return min(15, max(3, v))
        }
        set {
            defaults.set(min(15, max(3, newValue)), forKey: Key.autoRecollapseDelay)
            notifyChanged()
        }
    }

    var alarmTone: AlarmTone {
        get {
            guard let raw = defaults.string(forKey: Key.alarmTone),
                  let tone = AlarmTone(rawValue: raw) else { return .radar }
            return tone
        }
        set { defaults.set(newValue.rawValue, forKey: Key.alarmTone); notifyChanged() }
    }

    var showAudioAlerts: Bool {
        get { defaults.object(forKey: Key.showAudioAlerts) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showAudioAlerts); notifyChanged() }
    }

    var showBrightnessAlerts: Bool {
        get { defaults.object(forKey: Key.showBrightnessAlerts) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showBrightnessAlerts); notifyChanged() }
    }

    var showBatteryAlerts: Bool {
        get { defaults.object(forKey: Key.showBatteryAlerts) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showBatteryAlerts); notifyChanged() }
    }

    var showWiFiAlerts: Bool {
        get { defaults.object(forKey: Key.showWiFiAlerts) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showWiFiAlerts); notifyChanged() }
    }

    var showFocusAlerts: Bool {
        get { defaults.object(forKey: Key.showFocusAlerts) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showFocusAlerts); notifyChanged() }
    }

    var showUnlockAlerts: Bool {
        get { defaults.object(forKey: Key.showUnlockAlerts) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showUnlockAlerts); notifyChanged() }
    }

    var showScreenRecordingIndicator: Bool {
        get { defaults.object(forKey: Key.showScreenRecording) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showScreenRecording); notifyChanged() }
    }

    var showDownloadAlerts: Bool {
        get { defaults.object(forKey: Key.showDownloadAlerts) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showDownloadAlerts); notifyChanged() }
    }

    var showVolumeMountAlerts: Bool {
        get { defaults.object(forKey: Key.showVolumeMountAlerts) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showVolumeMountAlerts); notifyChanged() }
    }

    var showConnectivityAlerts: Bool {
        get { defaults.object(forKey: Key.showConnectivityAlerts) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showConnectivityAlerts); notifyChanged() }
    }

    var enableGlobalHotkeys: Bool {
        get { defaults.object(forKey: Key.enableGlobalHotkeys) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.enableGlobalHotkeys); notifyChanged() }
    }

    var clickOutsideToCollapse: Bool {
        get { defaults.object(forKey: Key.clickOutsideToCollapse) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.clickOutsideToCollapse); notifyChanged() }
    }

    var hoverToPeek: Bool {
        get { defaults.object(forKey: Key.hoverToPeek) as? Bool ?? false }
        set { defaults.set(newValue, forKey: Key.hoverToPeek); notifyChanged() }
    }

    var idleCapsuleWidth: Double {
        get {
            let v = defaults.object(forKey: Key.idleCapsuleWidth) as? Double ?? 100.0
            return min(140, max(84, v))
        }
        set {
            defaults.set(min(140, max(84, newValue)), forKey: Key.idleCapsuleWidth)
            notifyChanged()
        }
    }

    var enableClipboardHistory: Bool {
        get { defaults.object(forKey: Key.enableClipboardHistory) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.enableClipboardHistory); notifyChanged() }
    }

    var showIdleDashboard: Bool {
        get { defaults.object(forKey: Key.showIdleDashboard) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showIdleDashboard); notifyChanged() }
    }

    var showCalendarAlerts: Bool {
        get { defaults.object(forKey: Key.showCalendarAlerts) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showCalendarAlerts); notifyChanged() }
    }

    var showInputSourceHUD: Bool {
        get { defaults.object(forKey: Key.showInputSourceHUD) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showInputSourceHUD); notifyChanged() }
    }

    var showCapsLockHUD: Bool {
        get { defaults.object(forKey: Key.showCapsLockHUD) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showCapsLockHUD); notifyChanged() }
    }

    var showLowDiskAlert: Bool {
        get { defaults.object(forKey: Key.showLowDiskAlert) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showLowDiskAlert); notifyChanged() }
    }

    var showScreenshotAlerts: Bool {
        get { defaults.object(forKey: Key.showScreenshotAlerts) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showScreenshotAlerts); notifyChanged() }
    }

    var hideIdleInFullScreen: Bool {
        get { defaults.object(forKey: Key.hideIdleInFullScreen) as? Bool ?? false }
        set { defaults.set(newValue, forKey: Key.hideIdleInFullScreen); notifyChanged() }
    }

    var showOnLockScreen: Bool {
        get { defaults.object(forKey: Key.showOnLockScreen) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showOnLockScreen); notifyChanged() }
    }

    func resetToDefaults() {
        let keys = [
            Key.topMenuBarMode, Key.autoRecollapse, Key.autoRecollapseDelay, Key.alarmTone,
            Key.showAudioAlerts, Key.showBrightnessAlerts, Key.showBatteryAlerts, Key.showWiFiAlerts,
            Key.showFocusAlerts, Key.showUnlockAlerts, Key.showScreenRecording, Key.showDownloadAlerts,
            Key.showVolumeMountAlerts, Key.showConnectivityAlerts, Key.enableGlobalHotkeys,
            Key.clickOutsideToCollapse, Key.hoverToPeek, Key.idleCapsuleWidth,
            Key.enableClipboardHistory, Key.showIdleDashboard, Key.showCalendarAlerts,
            Key.showInputSourceHUD, Key.showCapsLockHUD, Key.showLowDiskAlert,
            Key.showScreenshotAlerts, Key.hideIdleInFullScreen, Key.showOnLockScreen
        ]
        for k in keys { defaults.removeObject(forKey: k) }
        notifyChanged()
    }
}
#endif
