import Foundation

// 單一檔案項目快照（供下載監控純邏輯計算使用，不依賴檔案系統 API，可完整單元測試）。
public struct DownloadFileEntry: Equatable {
    public let path: String
    public let name: String
    public let sizeBytes: Int64
    public let totalBytes: Int64?
    public let explicitProgress: Double?
    public let modifiedAgeSeconds: TimeInterval?
    public let hasDownloadError: Bool
    public let isPartial: Bool

    public static let partialSuffixes = [".crdownload", ".download", ".part", ".tmpdownload"]

    public init(
        path: String,
        name: String,
        sizeBytes: Int64,
        totalBytes: Int64? = nil,
        explicitProgress: Double? = nil,
        modifiedAgeSeconds: TimeInterval? = nil,
        hasDownloadError: Bool = false
    ) {
        self.path = path
        self.name = name
        self.sizeBytes = max(0, sizeBytes)
        if let t = totalBytes, t > 0 {
            self.totalBytes = t
        } else {
            self.totalBytes = nil
        }
        if let ep = explicitProgress, ep.isFinite, ep >= 0, ep <= 1 {
            self.explicitProgress = ep
        } else {
            self.explicitProgress = nil
        }
        self.modifiedAgeSeconds = modifiedAgeSeconds
        self.hasDownloadError = hasDownloadError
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

    public var progress: Double? {
        if let total = totalBytes, total > 0 {
            return min(1.0, max(0.0, Double(sizeBytes) / Double(total)))
        }
        return explicitProgress
    }
}

public struct ActiveDownloadState: Equatable {
    public let displayName: String
    public let path: String
    public let bytesDownloaded: Int64
    public let totalBytes: Int64?
    public let progress: Double?
    public let bytesPerSecond: Double
    public let isPaused: Bool
    public let activeCount: Int

    public var formattedSize: String {
        ByteRateFormatter.formatBytes(bytesDownloaded)
    }

    public var formattedTotal: String? {
        totalBytes.map { ByteRateFormatter.formatBytes($0) }
    }

    public var formattedSpeed: String {
        guard bytesPerSecond >= 1024 else { return "下載中" }
        return "\(ByteRateFormatter.formatBytes(Int64(bytesPerSecond)))/s"
    }

    // 收合膠囊右側顯示文字：暫停顯示「已暫停」、已知總大小顯示百分比、否則顯示速率。
    public var compactStatus: String {
        if isPaused { return "已暫停" }
        if let p = progress { return "\(Int((p * 100).rounded()))%" }
        return formattedSpeed
    }

    // 展開卡片副標題文字。
    public var detailText: String {
        if isPaused {
            if let total = formattedTotal {
                return "已暫停 · \(formattedSize) / \(total)"
            }
            return "已暫停 · 已下載 \(formattedSize)"
        }
        if let total = formattedTotal {
            let speedPart = bytesPerSecond >= 1024 ? "\(formattedSpeed) · " : ""
            return "\(speedPart)\(formattedSize) / \(total)"
        }
        return bytesPerSecond >= 1024
            ? "下載中 · \(formattedSpeed)（\(formattedSize)）"
            : "下載中 · \(formattedSize)"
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

// 追蹤瀏覽器下載目錄中的進行中檔案、進度比例、暫停／恢復、即時速度與完成事件。
// 自動忽略啟動前早已殘留或已取消的陳舊暫存檔，避免舊殘檔長時間卡住靈動島。
public struct DownloadTracker {
    private struct TrackedPartial {
        let cleanedName: String
        var lastBytes: Int64
        var lastTime: TimeInterval
        var lastGrowthTime: TimeInterval
        var smoothedSpeed: Double
        var isPaused: Bool
    }

    // 超過此秒數無任何位元組增長即判定為已暫停；暫停過久則自動淡出忽略直到再次增長。
    public static let pauseStallThreshold: TimeInterval = 3.5
    public static let staleInitialAgeLimit: TimeInterval = 30.0
    public static let pausedAutoRetireLimit: TimeInterval = 90.0

    private var partials: [String: TrackedPartial] = [:]
    private var ignoredStaleBytes: [String: Int64] = [:]

    public init() {}

    public mutating func update(entries: [DownloadFileEntry], now: TimeInterval) -> DownloadTrackerEvent {
        let partialEntries = entries.filter(\.isPartial)
        let finalByName: [String: DownloadFileEntry] = Dictionary(
            entries.filter { !$0.isPartial }.map { ($0.name, $0) },
            uniquingKeysWith: { first, second in second.sizeBytes >= first.sizeBytes ? second : first }
        )

        var currentKeys = Set<String>()
        var activeStates: [ActiveDownloadState] = []

        for entry in partialEntries.sorted(by: { $0.sizeBytes > $1.sizeBytes }) {
            currentKeys.insert(entry.path)

            // 檢查是否為先前已忽略的陳舊殘檔；唯有位元組再次增長（使用者重新繼續下載）才重新啟用追蹤。
            if let staleBaseline = ignoredStaleBytes[entry.path] {
                if entry.sizeBytes > staleBaseline && !entry.hasDownloadError {
                    ignoredStaleBytes.removeValue(forKey: entry.path)
                } else {
                    continue
                }
            }

            if var prev = partials[entry.path] {
                let dt = max(0.25, now - prev.lastTime)
                let delta = max(0, entry.sizeBytes - prev.lastBytes)
                if delta > 0 {
                    let instant = Double(delta) / dt
                    prev.smoothedSpeed = prev.smoothedSpeed > 0
                        ? (prev.smoothedSpeed * 0.55 + instant * 0.45)
                        : instant
                    prev.lastBytes = entry.sizeBytes
                    prev.lastGrowthTime = now
                    prev.isPaused = false
                } else {
                    let stalledFor = now - prev.lastGrowthTime
                    if entry.hasDownloadError || stalledFor >= Self.pauseStallThreshold {
                        prev.isPaused = true
                        prev.smoothedSpeed = 0
                    } else {
                        // 短暫緩衝尚未達暫停門檻時平滑衰減速率。
                        prev.smoothedSpeed *= 0.6
                    }
                    // 暫停超過 90 秒無動作自動退回忽略名單，避免永久常駐；恢復下載時會立刻重新顯示。
                    if prev.isPaused && stalledFor >= Self.pausedAutoRetireLimit {
                        partials.removeValue(forKey: entry.path)
                        ignoredStaleBytes[entry.path] = entry.sizeBytes
                        continue
                    }
                }
                prev.lastTime = now
                partials[entry.path] = prev
                activeStates.append(ActiveDownloadState(
                    displayName: entry.cleanedName,
                    path: entry.path,
                    bytesDownloaded: entry.sizeBytes,
                    totalBytes: entry.totalBytes,
                    progress: entry.progress,
                    bytesPerSecond: prev.isPaused ? 0 : prev.smoothedSpeed,
                    isPaused: prev.isPaused,
                    activeCount: 1
                ))
            } else {
                // 首次看到該暫存檔：若已超過 30 秒未異動或本身標記為錯誤／取消，視為歷史殘檔直接忽略。
                let isStale = (entry.modifiedAgeSeconds.map { $0 > Self.staleInitialAgeLimit } ?? false) || entry.hasDownloadError
                if isStale {
                    ignoredStaleBytes[entry.path] = entry.sizeBytes
                    continue
                }
                partials[entry.path] = TrackedPartial(
                    cleanedName: entry.cleanedName,
                    lastBytes: entry.sizeBytes,
                    lastTime: now,
                    lastGrowthTime: now,
                    smoothedSpeed: 0,
                    isPaused: false
                )
                activeStates.append(ActiveDownloadState(
                    displayName: entry.cleanedName,
                    path: entry.path,
                    bytesDownloaded: entry.sizeBytes,
                    totalBytes: entry.totalBytes,
                    progress: entry.progress,
                    bytesPerSecond: 0,
                    isPaused: false,
                    activeCount: 1
                ))
            }
        }

        // 清理已不存在於目錄中的忽略紀錄
        for key in Array(ignoredStaleBytes.keys) where !currentKeys.contains(key) {
            ignoredStaleBytes.removeValue(forKey: key)
        }

        // 檢查已消失的追蹤暫存檔是否已轉為最終完成檔案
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
        // 優先顯示仍在積極下載的項目，其次才顯示暫停中的項目。
        if let primary = activeStates.first(where: { !$0.isPaused }) ?? activeStates.first {
            return .active(ActiveDownloadState(
                displayName: primary.displayName,
                path: primary.path,
                bytesDownloaded: primary.bytesDownloaded,
                totalBytes: primary.totalBytes,
                progress: primary.progress,
                bytesPerSecond: primary.bytesPerSecond,
                isPaused: primary.isPaused,
                activeCount: activeStates.count
            ))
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
