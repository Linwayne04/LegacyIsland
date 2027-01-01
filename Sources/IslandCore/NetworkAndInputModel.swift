import Foundation

// 即時網路上下行吞吐量快照（純資料模型，跨平台可單元測試）。
public struct NetworkSpeedSnapshot: Equatable {
    public let rxBytesPerSec: Double
    public let txBytesPerSec: Double

    public static let zero = NetworkSpeedSnapshot(rxBytesPerSec: 0, txBytesPerSec: 0)

    public init(rxBytesPerSec: Double, txBytesPerSec: Double) {
        self.rxBytesPerSec = max(0, rxBytesPerSec.isFinite ? rxBytesPerSec : 0)
        self.txBytesPerSec = max(0, txBytesPerSec.isFinite ? txBytesPerSec : 0)
    }

    public var formattedDown: String { Self.formatRate(rxBytesPerSec) }
    public var formattedUp: String { Self.formatRate(txBytesPerSec) }

    public static func formatRate(_ bps: Double) -> String {
        let v = max(0, bps.isFinite ? bps : 0)
        if v >= 1_048_576 { return String(format: "%.1f MB/s", v / 1_048_576) }
        if v >= 1024 { return String(format: "%.0f KB/s", v / 1024) }
        return "\(Int(v.rounded())) B/s"
    }
}

// 依據兩次介面累計位元組差值計算即時上下行速度，安全處理介面重置或計數器回繞。
public struct NetworkThroughputTracker {
    private var prevRx: UInt64?
    private var prevTx: UInt64?
    private var prevTime: TimeInterval?

    public init() {}

    public mutating func update(rxBytes: UInt64, txBytes: UInt64, now: TimeInterval) -> NetworkSpeedSnapshot {
        defer {
            prevRx = rxBytes
            prevTx = txBytes
            prevTime = now
        }
        guard let lastRx = prevRx, let lastTx = prevTx, let lastTime = prevTime else {
            return .zero
        }
        let dt = now - lastTime
        guard dt > 0.05 else { return .zero }
        let dRx = rxBytes >= lastRx ? Double(rxBytes - lastRx) : 0
        let dTx = txBytes >= lastTx ? Double(txBytes - lastTx) : 0
        return NetworkSpeedSnapshot(rxBytesPerSec: dRx / dt, txBytesPerSec: dTx / dt)
    }
}

// 系統磁碟可用空間摘要模型。
public struct DiskStorageSnapshot: Equatable {
    public let freeBytes: Int64
    public let totalBytes: Int64

    public init(freeBytes: Int64, totalBytes: Int64) {
        self.freeBytes = max(0, freeBytes)
        self.totalBytes = max(0, totalBytes)
    }

    public var usedPercent: Int {
        guard totalBytes > 0 else { return 0 }
        let used = max(0, totalBytes - freeBytes)
        return min(100, max(0, Int((Double(used) / Double(totalBytes) * 100.0).rounded())))
    }

    // 剩餘低於 10 GB 或已用達 92% 時標記為空間偏低。
    public var isLowSpace: Bool {
        guard totalBytes > 0 else { return false }
        return freeBytes < 10_000_000_000 || usedPercent >= 92
    }

    // 剩餘低於 5 GB 時觸發一次主動提醒。
    public var isCriticalSpace: Bool {
        guard totalBytes > 0 else { return false }
        return freeBytes < 5_000_000_000
    }

    public var formattedFree: String {
        let gb = Double(freeBytes) / 1_000_000_000.0
        if gb >= 100 { return String(format: "%.0f GB", gb) }
        if gb >= 1 { return String(format: "%.1f GB", gb) }
        let mb = Double(freeBytes) / 1_000_000.0
        return String(format: "%.0f MB", mb)
    }
}

// 將 macOS Carbon TIS 輸入法識別碼與在地名稱正規化為精簡靈動島顯示標籤。
public struct InputSourceBadge: Equatable {
    public let identifier: String
    public let shortLabel: String
    public let fullName: String

    public init(identifier: String, localizedName: String?) {
        self.identifier = identifier
        let cleanName = (localizedName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.fullName = cleanName.isEmpty ? identifier : cleanName
        self.shortLabel = Self.resolveShortLabel(id: identifier, localizedName: cleanName)
    }

    private static func resolveShortLabel(id: String, localizedName: String) -> String {
        let lower = id.lowercased()
        if lower.hasSuffix(".abc") || lower.hasSuffix(".us") || localizedName.uppercased() == "ABC" || localizedName.uppercased() == "U.S." {
            return "ABC"
        }
        if lower.contains("zhuyin") || localizedName.contains("注音") { return "注音" }
        if lower.contains("cangjie") || localizedName.contains("倉頡") { return "倉頡" }
        if lower.contains("sucheng") || localizedName.contains("速成") { return "速成" }
        if lower.contains("pinyin") || lower.contains("scim.itabc") || localizedName.contains("拼音") { return "拼音" }
        if lower.contains("japanese") || lower.contains("kotoeri") || localizedName.contains("日") { return "日本語" }
        if lower.contains("korean") || localizedName.contains("韓") { return "한국어" }
        if !localizedName.isEmpty {
            return String(localizedName.prefix(12))
        }
        if let last = id.split(separator: ".").last {
            return String(last.prefix(12))
        }
        return "輸入法"
    }
}

// 格式化 IOKit 電池預估剩餘使用或充滿時間（分鐘）。
public enum BatteryTimeFormatter {
    public static func format(minutes: Int?, ac: Bool) -> String? {
        guard let mins = minutes, mins > 0, mins < 24 * 60 else { return nil }
        let h = mins / 60
        let m = mins % 60
        let span: String
        if h > 0 && m > 0 {
            span = "\(h)h\(m)m"
        } else if h > 0 {
            span = "\(h)h"
        } else {
            span = "\(m)m"
        }
        return ac ? "約\(span)滿" : "剩\(span)"
    }
}
