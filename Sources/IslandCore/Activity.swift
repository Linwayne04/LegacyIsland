import Foundation

// 活動種類固定；外部程序只能提交顯示資訊，不能取得認證權限。
public enum ActivityKind: String, Codable, CaseIterable {
    case face, research, agent, music, battery, system
    public var priority: Int {
        switch self {
        case .face: return 50
        case .research: return 45
        case .system: return 40
        case .battery: return 30
        case .agent: return 20
        case .music: return 10
        }
    }
}

public struct Activity: Codable, Equatable {
    public let id: String
    public let kind: ActivityKind
    public let title: String
    public let detail: String
    public let progress: Double?
    public let ttl: Double
    public init(id: String, kind: ActivityKind, title: String, detail: String = "", progress: Double? = nil, ttl: Double = 8) {
        self.id = id; self.kind = kind; self.title = title; self.detail = detail
        self.progress = progress; self.ttl = ttl
    }
    // 避免異常資料、超長文字及無限存留的活動。
    public var isValid: Bool {
        !id.isEmpty && id.utf8.count <= 128 && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.count <= 80 && detail.count <= 120 && ttl.isFinite && (1...300).contains(ttl) && (progress.map { $0.isFinite && (0...1).contains($0) } ?? true)
    }
    public static let notification = Notification.Name("local.legacyisland.activity.v1")
}

// 使用單調時間（systemUptime）避免調整系統時鐘導致逾時失效。
public struct ActivityStore {
    private struct Entry { let activity: Activity; let expires: TimeInterval; let sequence: UInt64 }
    private var entries: [String: Entry] = [:]
    private var sequence: UInt64 = 0
    public init() {}
    public mutating func submit(_ activity: Activity, now: TimeInterval) -> Bool {
        guard activity.isValid, now.isFinite else { return false }
        prune(now: now)
        // 限制佇列大小；同一 ID 更新，不累積重複項目。
        guard entries[activity.id] != nil || entries.count < 32 else { return false }
        sequence &+= 1
        entries[activity.id] = Entry(activity: activity, expires: now + activity.ttl, sequence: sequence)
        return true
    }
    public mutating func prune(now: TimeInterval) { entries = entries.filter { $0.value.expires > now } }
    public mutating func remove(_ id: String) { entries.removeValue(forKey: id) }
    public mutating func clear() { entries.removeAll() }
    // 一次取得全部活動的穩定優先級快照；同級維持原有最近更新優先規則。
    public mutating func snapshot(now: TimeInterval) -> [Activity] {
        prune(now: now)
        return entries.values.sorted { a, b in
            if a.activity.kind.priority == b.activity.kind.priority { return a.sequence > b.sequence }
            return a.activity.kind.priority > b.activity.kind.priority
        }.map(\.activity)
    }
    public mutating func current(now: TimeInterval) -> Activity? {
        snapshot(now: now).first
    }
}
