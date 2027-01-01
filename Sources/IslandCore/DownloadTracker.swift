import Foundation

// 單一檔案項目快照（供下載監控純邏輯計算使用，不依賴檔案系統 API，可完整單元測試）。
public struct DownloadFileEntry: Equatable {
    public let path: String
    public let name: String
    public let sizeBytes: Int64
    public let isPartial: Bool

    public static let partialSuffixes = [".crdownload", ".download", ".part", ".tmpdownload"]

    public init(path: String, name: String, sizeBytes: Int64) {
        self.path = path
        self.name = name
        self.sizeBytes = max(0, sizeBytes)
        let lower = name.lowercased()
        self.isPartial = Self.partialSuffixes.contains { lower.hasSuffix($0) }
    }

    // 去除瀏覽器暫存副檔名後的顯示檔名（例如 "Archive.zip.crdownload" -> "Archive.zip"）。
    public var cleanedName: String {
        let lower = name.lowercased()
        for suffix in Self.partialSuffixes where lower.hasSuffix(suffix) {
            let trimmed = String(name.dropLast(suffix.count))
            if !trimmed.isEmpty { return trimmed }
        }
        return name
    }
}

public struct ActiveDownloadState: Equatable {
    public let displayName: String
    public let path: String
    public let bytesDownloaded: Int64
    public let bytesPerSecond: Double
    public let activeCount: Int

    public var formattedSize: String {
        ByteRateFormatter.formatBytes(bytesDownloaded)
    }

    public var formattedSpeed: String {
        guard bytesPerSecond >= 1024 else { return formattedSize }
        return "\(ByteRateFormatter.formatBytes(Int64(bytesPerSecond)))/s"
    }
}

public enum DownloadTrackerEvent: Equatable {
    case active(ActiveDownloadState)
    case completed(displayName: String, path: String, sizeBytes: Int64)
    case idle
}

public enum ByteRateFormatter {
    public static func formatBytes(_ bytes: Int64) -> String {
        let b = Double(max(0, bytes))
        if b >= 1_073_741_824 { return String(format: "%.2f GB", b / 1_073_741_824) }
        if b >= 1_048_576 { return String(format: "%.1f MB", b / 1_048_576) }
        if b >= 1024 { return String(format: "%.0f KB", b / 1024) }
        return "\(Int(b)) B"
    }
}

// 追蹤瀏覽器下載目錄中的進行中檔案、即時速度與完成事件。
public struct DownloadTracker {
    private struct TrackedPartial {
        let cleanedName: String
        var lastBytes: Int64
        var lastTime: TimeInterval
        var smoothedSpeed: Double
    }

    private var partials: [String: TrackedPartial] = [:]

    public init() {}

    public mutating func update(entries: [DownloadFileEntry], now: TimeInterval) -> DownloadTrackerEvent {
        let partialEntries = entries.filter(\.isPartial)
        let finalByName: [String: DownloadFileEntry] = Dictionary(
            entries.filter { !$0.isPartial }.map { ($0.name, $0) },
            uniquingKeysWith: { first, second in second.sizeBytes >= first.sizeBytes ? second : first }
        )

        var currentKeys = Set<String>()
        var primaryState: ActiveDownloadState?

        // 更新所有仍在進行中的下載項目與平滑傳輸速率
        for entry in partialEntries.sorted(by: { $0.sizeBytes > $1.sizeBytes }) {
            currentKeys.insert(entry.path)
            let speed: Double
            if var prev = partials[entry.path] {
                let dt = max(0.25, now - prev.lastTime)
                let delta = max(0, entry.sizeBytes - prev.lastBytes)
                let instant = Double(delta) / dt
                speed = prev.smoothedSpeed > 0 ? (prev.smoothedSpeed * 0.6 + instant * 0.4) : instant
                prev.lastBytes = entry.sizeBytes
                prev.lastTime = now
                prev.smoothedSpeed = speed
                partials[entry.path] = prev
            } else {
                speed = 0
                partials[entry.path] = TrackedPartial(
                    cleanedName: entry.cleanedName,
                    lastBytes: entry.sizeBytes,
                    lastTime: now,
                    smoothedSpeed: 0
                )
            }
            if primaryState == nil {
                primaryState = ActiveDownloadState(
                    displayName: entry.cleanedName,
                    path: entry.path,
                    bytesDownloaded: entry.sizeBytes,
                    bytesPerSecond: speed,
                    activeCount: partialEntries.count
                )
            }
        }

        // 檢查已消失的暫存檔是否已轉為最終完成檔案
        var completedEvent: DownloadTrackerEvent?
        for (oldPath, tracked) in partials where !currentKeys.contains(oldPath) {
            partials.removeValue(forKey: oldPath)
            if let finished = finalByName[tracked.cleanedName] {
                completedEvent = .completed(
                    displayName: finished.name,
                    path: finished.path,
                    sizeBytes: finished.sizeBytes
                )
            }
        }

        if let completed = completedEvent {
            return completed
        }
        if let active = primaryState {
            return .active(active)
        }
        return .idle
    }
}

// 藍牙音訊／週邊裝置電量資料格式化（同時支援單一電量與 AirPods 左／右耳／充電盒電量）。
public struct BluetoothBatteryInfo: Equatable {
    public let deviceName: String
    public let singlePercent: Int?
    public let leftPercent: Int?
    public let rightPercent: Int?
    public let casePercent: Int?

    public init(
        deviceName: String,
        singlePercent: Int? = nil,
        leftPercent: Int? = nil,
        rightPercent: Int? = nil,
        casePercent: Int? = nil
    ) {
        self.deviceName = deviceName
        self.singlePercent = singlePercent.map { min(100, max(0, $0)) }
        self.leftPercent = leftPercent.map { min(100, max(0, $0)) }
        self.rightPercent = rightPercent.map { min(100, max(0, $0)) }
        self.casePercent = casePercent.map { min(100, max(0, $0)) }
    }

    public var primaryProgress: Double? {
        if let single = singlePercent {
            return Double(single) / 100.0
        }
        let buds = [leftPercent, rightPercent].compactMap { $0 }
        if !buds.isEmpty {
            let avg = Double(buds.reduce(0, +)) / Double(buds.count)
            return avg / 100.0
        }
        if let c = casePercent {
            return Double(c) / 100.0
        }
        return nil
    }

    public var detailText: String {
        var parts: [String] = []
        if let l = leftPercent { parts.append("左 \(l)%") }
        if let r = rightPercent { parts.append("右 \(r)%") }
        if let c = casePercent { parts.append("盒 \(c)%") }
        if !parts.isEmpty {
            return "藍牙已連線 · " + parts.joined(separator: " · ")
        }
        if let s = singlePercent {
            return "藍牙已連線 · 電量 \(s)%"
        }
        return "藍牙音訊已連線"
    }
}
