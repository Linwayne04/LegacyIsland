// 舊版 macOS SDK 須明確匯入 CoreGraphics；Linux 使用 Foundation 的幾何實作。
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// 純幾何模型，不依賴 AppKit，可在 Linux 驗證外接顯示器及負座標。
public struct IslandDisplay: Equatable {
    public let id: UInt32
    public let visibleFrame: CGRect
    public init(id: UInt32, visibleFrame: CGRect) {
        self.id = id
        self.visibleFrame = visibleFrame
    }
    public var usable: Bool {
        let f = visibleFrame
        return [f.origin.x, f.origin.y, f.width, f.height, f.maxX, f.maxY].allSatisfy(\.isFinite)
            && f.width > 0 && f.height > 0
    }
}

public enum IslandPlacement {
    // 優先遵循系統主要顯示器；僅在拓撲更新中暫時無法匹配時保留上一個有效顯示器。
    public static func select(_ displays: [IslandDisplay], preferred: UInt32?, main: UInt32?) -> IslandDisplay? {
        let usable = displays.filter(\.usable)
        return usable.first { $0.id == main } ?? usable.first { $0.id == preferred } ?? usable.first
    }

    // 面板永遠限制在可用畫面內；保留選單列與 Dock 排除區域。
    public static func frame(in display: IslandDisplay, expanded: Bool, hasActivity: Bool, secondaryCount: Int = 0) -> CGRect? {
        guard display.usable else { return nil }
        let visible = display.visibleFrame
        let width = min(visible.width, expanded ? 300 : (hasActivity ? 250 : 110))
        // 展開時最多容納兩列次要活動，剩餘數量由摘要顯示。
        let height = min(visible.height, expanded ? 90 + CGFloat(min(2, max(0, secondaryCount))) * 24 : 32)
        let topGap = min(5, max(0, visible.height - height))
        return CGRect(x: visible.midX - width / 2, y: visible.maxY - height - topGap, width: width, height: height)
    }
}
