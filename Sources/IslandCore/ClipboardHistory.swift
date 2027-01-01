import Foundation

// 剪貼簿歷史項目（僅保留一般純文字／網址，於收集端自動排除密碼管理器標記之機敏資料）。
public struct ClipboardEntry: Identifiable, Equatable {
    public let id: String
    public let text: String
    public let preview: String
    public let isURL: Bool
    public let copiedAt: TimeInterval

    public init(text: String, copiedAt: TimeInterval) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = String(trimmed.prefix(128)) + "#\(trimmed.count)"
        self.text = text
        let singleLine = trimmed
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
        self.preview = String(singleLine.prefix(80))
        let lower = trimmed.lowercased()
        self.isURL = (lower.hasPrefix("https://") || lower.hasPrefix("http://")) && !trimmed.contains(" ")
        self.copiedAt = copiedAt
    }
}

// 固定容量的記憶體剪貼簿歷史（不寫入磁碟、自動去重並將最新移至頂端）。
public struct ClipboardHistoryStore {
    public static let defaultCapacity = 12
    public static let maxTextBytes = 16 * 1024

    public let capacity: Int
    public private(set) var entries: [ClipboardEntry] = []

    public init(capacity: Int = defaultCapacity) {
        self.capacity = max(1, capacity)
    }

    public var isEmpty: Bool { entries.isEmpty }

    @discardableResult
    public mutating func record(_ text: String, now: TimeInterval) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, text.utf8.count <= Self.maxTextBytes else { return false }
        let entry = ClipboardEntry(text: text, copiedAt: now)
        if entries.first?.text == text {
            return false
        }
        entries.removeAll { $0.text == text }
        entries.insert(entry, at: 0)
        if entries.count > capacity {
            entries = Array(entries.prefix(capacity))
        }
        return true
    }

    public mutating func remove(id: String) {
        entries.removeAll { $0.id == id }
    }

    public mutating func clear() {
        entries.removeAll()
    }
}
