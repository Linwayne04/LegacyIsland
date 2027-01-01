import Foundation

// 剪貼簿歷史項目（僅保留一般純文字／網址，支援釘選置頂，於收集端自動排除密碼管理器標記之機敏資料）。
public struct ClipboardEntry: Identifiable, Equatable {
    public let id: String
    public let text: String
    public let preview: String
    public let isURL: Bool
    public let copiedAt: TimeInterval
    public var isPinned: Bool

    public init(text: String, copiedAt: TimeInterval, isPinned: Bool = false) {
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
        self.isPinned = isPinned
    }
}

// 固定容量的記憶體剪貼簿歷史（不寫入磁碟、自動去重、釘選項目永置頂且不受一般清除影響）。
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
        let wasPinned = entries.first(where: { $0.text == text })?.isPinned ?? false
        if !wasPinned, entries.first(where: { !$0.isPinned })?.text == text {
            return false
        }
        let entry = ClipboardEntry(text: text, copiedAt: now, isPinned: wasPinned)
        entries.removeAll { $0.text == text }
        if wasPinned {
            entries.insert(entry, at: 0)
        } else {
            let insertIdx = entries.firstIndex(where: { !$0.isPinned }) ?? entries.endIndex
            entries.insert(entry, at: insertIdx)
        }
        trimToCapacity()
        return true
    }

    public mutating func togglePin(id: String) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        var item = entries.remove(at: idx)
        item.isPinned.toggle()
        if item.isPinned {
            entries.insert(item, at: 0)
        } else {
            let insertIdx = entries.firstIndex(where: { !$0.isPinned }) ?? entries.endIndex
            entries.insert(item, at: insertIdx)
        }
    }

    public mutating func remove(id: String) {
        entries.removeAll { $0.id == id }
    }

    // 預設保留釘選項目；若目前全部皆為釘選項目或指定 keepPinned=false 則全部清空。
    public mutating func clear(keepPinned: Bool = false) {
        if keepPinned {
            let hadUnpinned = entries.contains { !$0.isPinned }
            if hadUnpinned {
                entries.removeAll { !$0.isPinned }
                return
            }
        }
        entries.removeAll()
    }

    private mutating func trimToCapacity() {
        while entries.count > capacity {
            if let lastUnpinned = entries.lastIndex(where: { !$0.isPinned }) {
                entries.remove(at: lastUnpinned)
            } else {
                entries.removeLast()
            }
        }
    }
}
