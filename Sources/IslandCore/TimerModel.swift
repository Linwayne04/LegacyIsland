import Foundation

// 倒數計時器核心狀態機（純邏輯，不依賴 AppKit，可於單元測試驗證）。
public struct IslandTimer: Equatable {
    public let label: String
    public private(set) var totalDuration: TimeInterval
    private var endTime: TimeInterval?
    private var pausedRemaining: TimeInterval
    public private(set) var isPaused: Bool

    public init(label: String = "計時器", duration: TimeInterval, now: TimeInterval) {
        let clamped = max(1, duration)
        self.label = label
        self.totalDuration = clamped
        self.endTime = now + clamped
        self.pausedRemaining = clamped
        self.isPaused = false
    }

    public var isPomodoroWork: Bool {
        label.contains("番茄") && !label.contains("休息")
    }

    // 取得目前剩餘秒數（大於等於 0）。
    public func remaining(now: TimeInterval) -> TimeInterval {
        if isPaused { return max(0, pausedRemaining) }
        guard let end = endTime else { return 0 }
        return max(0, end - now)
    }

    public func isFinished(now: TimeInterval) -> Bool {
        !isPaused && remaining(now: now) <= 0
    }

    public func progress(now: TimeInterval) -> Double {
        guard totalDuration > 0 else { return 1 }
        return min(1, max(0, 1 - remaining(now: now) / totalDuration))
    }

    public mutating func togglePause(now: TimeInterval) {
        if isPaused {
            endTime = now + pausedRemaining
            isPaused = false
        } else {
            pausedRemaining = remaining(now: now)
            endTime = nil
            isPaused = true
        }
    }

    // 延長目前計時器時間（例如點選「+1 分鐘」快速延長，上限 24 小時）。
    public mutating func extend(by seconds: TimeInterval, now: TimeInterval) {
        guard seconds.isFinite, seconds > 0 else { return }
        let added = min(seconds, 86400)
        totalDuration = min(86400, totalDuration + added)
        if isPaused {
            pausedRemaining = min(86400, pausedRemaining + added)
        } else if let end = endTime {
            let base = max(now, end)
            endTime = min(now + 86400, base + added)
        }
    }

    // 格式化為 MM:SS 或 H:MM:SS（與 iPhone 靈動島倒數格式一致）。
    public func formattedRemaining(now: TimeInterval) -> String {
        let secs = Int(ceil(remaining(now: now)))
        let h = secs / 3600
        let m = (secs % 3600) / 60
        let s = secs % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
}
