import Foundation

// 檔案暫存托盤項目（純資料結構，不依賴 AppKit）。
public struct ShelfItem: Equatable, Identifiable {
    public let id: String
    public let path: String
    public let name: String
    public let addedAt: TimeInterval

    public init(path: String, addedAt: TimeInterval) {
        let normalized = (path as NSString).standardizingPath
        self.id = normalized
        self.path = normalized
        let last = (normalized as NSString).lastPathComponent
        self.name = last.isEmpty ? normalized : last
        self.addedAt = addedAt
    }
}

// 檔案暫存托盤儲存器：自動去重、限制上限，方便拖放暫存與二次拖出。
public struct FileShelfStore: Equatable {
    public static let maxItems = 12
    public private(set) var items: [ShelfItem] = []

    public init() {}

    public var isEmpty: Bool { items.isEmpty }
    public var count: Int { items.count }

    @discardableResult
    public mutating func add(paths: [String], now: TimeInterval) -> Int {
        var added = 0
        for raw in paths {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let item = ShelfItem(path: trimmed, addedAt: now)
            items.removeAll { $0.id == item.id }
            items.insert(item, at: 0)
            added += 1
        }
        if items.count > Self.maxItems {
            items = Array(items.prefix(Self.maxItems))
        }
        return added
    }

    public mutating func remove(id: String) {
        items.removeAll { $0.id == id }
    }

    public mutating func clear() {
        items.removeAll()
    }
}
