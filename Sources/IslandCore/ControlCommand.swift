import Foundation

// 透過本機 DistributedNotification 控制 LegacyIsland（計時器／展開收合／暫存托盤），
// 嚴格限定白名單動作與數值範圍，不傳遞任何憑證或系統指令。
public struct IslandControlCommand: Codable, Equatable {
    public static let notification = Notification.Name("com.legacyisland.control")

    public enum Action: String, Codable, Equatable {
        case toggle
        case toggleShelf
        case toggleClipboard
        case toggleAudioOutputs
        case toggleMicMute
        case toggleScratchpad
        case toggleKeepAwake
        case timerStart
        case timerTogglePause
        case timerCancel
    }

    public let version: Int
    public let action: Action
    public let duration: TimeInterval?
    public let label: String?

    public init(action: Action, duration: TimeInterval? = nil, label: String? = nil, version: Int = 1) {
        self.version = version
        self.action = action
        self.duration = duration
        self.label = label
    }

    public var isValid: Bool {
        guard version == 1 else { return false }
        switch action {
        case .toggle, .toggleShelf, .toggleClipboard, .toggleAudioOutputs, .toggleMicMute, .toggleScratchpad, .toggleKeepAwake, .timerTogglePause, .timerCancel:
            return true
        case .timerStart:
            guard let d = duration, d.isFinite, d >= 1, d <= 86400 else { return false }
            if let l = label, l.utf8.count > 64 { return false }
            return true
        }
    }
}

// 解析人類可讀時長字串（例如 "90"、"5m"、"25m"、"1h30m"、"2m30s"）。
public enum DurationParser {
    public static func parse(_ raw: String) -> TimeInterval? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty else { return nil }
        if let plain = Double(s), plain.isFinite, plain >= 1, plain <= 86400 {
            return plain.rounded()
        }
        var total: Double = 0
        var numberBuffer = ""
        var matchedUnit = false
        for ch in s {
            if ch.isNumber || ch == "." {
                numberBuffer.append(ch)
            } else if ch == "h" || ch == "m" || ch == "s" {
                guard let val = Double(numberBuffer), val.isFinite, val >= 0 else { return nil }
                numberBuffer = ""
                matchedUnit = true
                switch ch {
                case "h": total += val * 3600
                case "m": total += val * 60
                case "s": total += val
                default: break
                }
            } else {
                return nil
            }
        }
        if !numberBuffer.isEmpty || !matchedUnit { return nil }
        guard total >= 1, total <= 86400 else { return nil }
        return total.rounded()
    }
}

// 解析 macOS Monterey 專注模式（~/Library/DoNotDisturb/DB/Assertions.json）目前狀態。
public struct FocusAssertionState: Equatable {
    public let isActive: Bool
    public let modeIdentifier: String?
    public let displayName: String

    public static let inactive = FocusAssertionState(isActive: false, modeIdentifier: nil, displayName: "專注模式")

    public init(isActive: Bool, modeIdentifier: String?, displayName: String) {
        self.isActive = isActive
        self.modeIdentifier = modeIdentifier
        self.displayName = displayName
    }
}

public enum FocusAssertionParser {
    public static func parse(_ data: Data, customNames: [String: String] = [:]) -> FocusAssertionState? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["data"] as? [[String: Any]],
              let first = entries.first else { return nil }

        let records: [[String: Any]]
        if let arr = first["storeAssertionRecords"] as? [[String: Any]] {
            records = arr
        } else if let dict = first["storeAssertionRecords"] as? [String: Any] {
            records = dict.values.compactMap { $0 as? [String: Any] }
        } else {
            return .inactive
        }

        guard let active = records.last else {
            return .inactive
        }
        let details = (active["assertionDetails"] as? [String: Any])
            ?? ((active["assertion"] as? [String: Any])?["assertionDetails"] as? [String: Any])
        let modeID = details?["assertionDetailsModeIdentifier"] as? String
        let name = displayName(for: modeID, customNames: customNames)
        return FocusAssertionState(isActive: true, modeIdentifier: modeID, displayName: name)
    }

    public static func parseModeNames(_ data: Data) -> [String: String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["data"] as? [[String: Any]],
              let cfgs = entries.first?["modeConfigurations"] as? [String: Any] else { return [:] }
        var result: [String: String] = [:]
        for (modeID, raw) in cfgs {
            if let entry = raw as? [String: Any],
               let mode = entry["mode"] as? [String: Any],
               let name = mode["name"] as? String, !name.isEmpty {
                result[modeID] = name
            }
        }
        return result
    }

    public static func displayName(for modeIdentifier: String?, customNames: [String: String] = [:]) -> String {
        guard let id = modeIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
            return "勿擾模式"
        }
        switch id {
        case "com.apple.donotdisturb.mode.default": return "勿擾模式"
        case "com.apple.sleep.sleep-mode": return "睡眠專注"
        case "com.apple.focus.work": return "工作專注"
        case "com.apple.focus.personal": return "個人專注"
        case "com.apple.focus.gaming": return "遊戲專注"
        case "com.apple.focus.fitness": return "體能訓練"
        case "com.apple.focus.reading": return "閱讀專注"
        case "com.apple.focus.mindfulness": return "正念專注"
        case "com.apple.focus.driving": return "開車專注"
        case "com.apple.focus.reduce-interruptions": return "減少干擾"
        default:
            if let custom = customNames[id], !custom.isEmpty {
                return custom
            }
            if let suffix = id.split(separator: ".").last, !suffix.isEmpty {
                return "專注 · \(suffix)"
            }
            return "專注模式"
        }
    }
}

// 電池充放電與低電量門檻追蹤器：避免同門檻重複洗版提醒。
public enum BatteryAlertEvent: Equatable {
    case pluggedIn(percent: Int)
    case unplugged(percent: Int)
    case lowBattery(percent: Int, critical: Bool)
}

public struct BatteryAlertTracker {
    private var lastAC: Bool?
    private var warned20 = false
    private var warned10 = false

    public init() {}

    public mutating func update(percent: Int, ac: Bool) -> BatteryAlertEvent? {
        let clamped = min(100, max(0, percent))
        defer { lastAC = ac }

        if ac {
            warned20 = false
            warned10 = false
        }

        if let prevAC = lastAC, prevAC != ac {
            return ac ? .pluggedIn(percent: clamped) : .unplugged(percent: clamped)
        }

        if !ac {
            if clamped <= 10 && !warned10 {
                warned10 = true
                warned20 = true
                return .lowBattery(percent: clamped, critical: true)
            }
            if clamped <= 20 && clamped > 10 && !warned20 {
                warned20 = true
                return .lowBattery(percent: clamped, critical: false)
            }
            if clamped > 22 {
                warned20 = false
                warned10 = false
            }
        }
        return nil
    }
}
