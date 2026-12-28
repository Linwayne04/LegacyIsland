// 舊版 macOS SDK 須明確匯入 CoreGraphics；Linux 使用 Foundation 的幾何實作。
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// 純幾何模型，不依賴 AppKit，可在 Linux 驗證外接顯示器及負座標。
public struct IslandDisplay: Equatable {
    public let id: UInt32
    public let visibleFrame: CGRect
    // 系統回報的原生保留區（全域座標）；沒有瀏海的顯示器為 nil。
    public let notch: CGRect?
    public init(id: UInt32, visibleFrame: CGRect, notch: CGRect? = nil) {
        self.id = id
        self.visibleFrame = visibleFrame
        self.notch = notch
    }
    public var usable: Bool {
        let f = visibleFrame
        return [f.origin.x, f.origin.y, f.width, f.height, f.maxX, f.maxY].allSatisfy(\.isFinite)
            && f.width > 0 && f.height > 0
    }
}

public enum IslandPlacement {
    // 伸入瀏海下緣、與瀏海相連的頸部高度；只佔瀏海旁不到 8 點，不影響選單列項目。
    public static let neckHeight: CGFloat = 10
    // 展開時頂邊兩側向外延伸的反向弧寬度。
    public static let flareWidth: CGFloat = 12

    // 由安全區高度與左右輔助區推得保留區；任何一項無效即視為沒有瀏海。
    public static func notch(screen: CGRect, safeTop: CGFloat, left: CGRect?, right: CGRect?) -> CGRect? {
        guard let left = left, let right = right, safeTop.isFinite, safeTop > 0, safeTop < screen.height,
              left.width > 0, right.width > 0, left.maxX.isFinite, right.minX.isFinite,
              left.maxX > screen.minX, right.minX < screen.maxX, right.minX > left.maxX else { return nil }
        return CGRect(x: left.maxX, y: screen.maxY - safeTop, width: right.minX - left.maxX, height: safeTop)
    }

    // 優先遵循系統主要顯示器；僅在拓撲更新中暫時無法匹配時保留上一個有效顯示器。
    public static func select(_ displays: [IslandDisplay], preferred: UInt32?, main: UInt32?) -> IslandDisplay? {
        let usable = displays.filter(\.usable)
        return usable.first { $0.id == main } ?? usable.first { $0.id == preferred } ?? usable.first
    }

    // 面板永遠限制在可用畫面內；保留選單列與 Dock 排除區域。
    public static func frame(in display: IslandDisplay, expanded: Bool, hasActivity: Bool, secondaryCount: Int = 0) -> CGRect? {
        guard display.usable else { return nil }
        let visible = display.visibleFrame
        // 閒置時收進保留區內，不佔用選單列。
        // 視窗伺服器以整數點放置視窗；底邊向上取整，避免露出瀏海下緣。
        if let notch = display.notch, !expanded, !hasActivity {
            let bottom = notch.minY.rounded(.up)
            return CGRect(x: notch.minX, y: bottom, width: notch.width, height: notch.maxY - bottom)
        }
        let width = min(visible.width, expanded ? 300 : (hasActivity ? 250 : 110))
        // 展開時最多容納兩列次要活動，剩餘數量由摘要顯示。
        let height = min(visible.height, expanded ? 90 + CGFloat(min(2, max(0, secondaryCount))) * 24 : 32)
        // 有瀏海時以保留區為中心，本體頂邊緊貼其下緣，另有頸部伸入瀏海，不遮住左右的選單列項目；取整最多上移不到 1 點，避免露出細縫。
        if let notch = display.notch {
            let full = min(visible.width, expanded ? width + flareWidth * 2 : width)
            let x = min(max(notch.midX - full / 2, visible.minX), visible.maxX - full)
            return CGRect(x: x, y: (notch.minY - height).rounded(.up), width: full, height: height + neckHeight)
        }
        let topGap = min(5, max(0, visible.height - height))
        return CGRect(x: visible.midX - width / 2, y: visible.maxY - height - topGap, width: width, height: height)
    }
}
