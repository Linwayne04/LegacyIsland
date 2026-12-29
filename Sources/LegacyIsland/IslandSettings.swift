#if os(macOS)
import Foundation

// 計時器結束鈴聲選項（優先對應 macOS 內建 ToneLibrary / System Sounds）。
enum AlarmTone: String, CaseIterable {
    case radar
    case beacon
    case glass
    case silent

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

// 持久偏好設定（UserDefaults），無需修改系統設定或外部檔案。
final class IslandSettings {
    private let defaults = UserDefaults.standard
    private enum Key {
        static let topMenuBarMode = "LegacyIsland.TopMenuBarMode"
        static let autoRecollapse = "LegacyIsland.AutoRecollapseRightBar"
        static let alarmTone = "LegacyIsland.AlarmTone"
    }

    var topMenuBarMode: Bool {
        get { defaults.object(forKey: Key.topMenuBarMode) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.topMenuBarMode) }
    }

    var autoRecollapseRightBar: Bool {
        get { defaults.object(forKey: Key.autoRecollapse) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.autoRecollapse) }
    }

    var alarmTone: AlarmTone {
        get {
            guard let raw = defaults.string(forKey: Key.alarmTone),
                  let tone = AlarmTone(rawValue: raw) else { return .radar }
            return tone
        }
        set { defaults.set(newValue.rawValue, forKey: Key.alarmTone) }
    }
}
#endif
