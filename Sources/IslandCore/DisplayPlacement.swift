// 舊版 macOS SDK 須明確匯入 CoreGraphics；Linux 使用 Foundation 的幾何實作。
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// 純幾何模型，不依賴 AppKit，可在 Linux 驗證外接顯示器及負座標。
public struct IslandDisplay: Equatable {
    public let id: UInt32
    public let visibleFrame: CGRect
    // 完整螢幕範圍（全域座標）；未提供時以 visibleFrame 取代。
    public let screenFrame: CGRect
    // 系統回報的原生保留區（全域座標）；沒有瀏海的顯示器為 nil。
    public let notch: CGRect?
    public init(id: UInt32, visibleFrame: CGRect, screenFrame: CGRect? = nil, notch: CGRect? = nil) {
        self.id = id
        self.visibleFrame = visibleFrame
        self.screenFrame = screenFrame ?? visibleFrame
        self.notch = notch
    }
    public var usable: Bool {
        let f = visibleFrame
        return [f.origin.x, f.origin.y, f.width, f.height, f.maxX, f.maxY].allSatisfy(\.isFinite)
            && f.width > 0 && f.height > 0
    }
}

// 頂部居中膠囊的內容形態，用於依比例決定收合與展開尺寸。
public enum TopCapsuleMode: Equatable {
    case idle
    case music
    case timer
    case splitMusicTimer
    case shelf
    case clipboard
    case audioOutputs
    case scratchpad
    case meeting
    case screenshot
    case face
    case activity
}

// 頂部居中膠囊的避讓計算結果。
public struct TopCapsuleLayout: Equatable {
    public let frame: CGRect
    // 左側 App 選單已伸入中央區域時設為 true，通知介面暫時隱藏膠囊。
    public let hiddenForLeftMenu: Bool
    // 左側 App 選單接近中央時，膠囊是否已自動縮窄。
    public let compactedForLeftMenu: Bool
    public init(frame: CGRect, hiddenForLeftMenu: Bool, compactedForLeftMenu: Bool) {
        self.frame = frame
        self.hiddenForLeftMenu = hiddenForLeftMenu
        self.compactedForLeftMenu = compactedForLeftMenu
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

    // 無原生瀏海螢幕的「最頂居中＋左側選單自動避讓」佈局：
    // 收合時嵌在選單列正中央（依 iPhone 靈動島比例：閒置 100 pt、音樂 152 pt、活動 210 pt）；
    // 展開時提供充裕高度與圓角空間避免裁切；若前景 App 左側選單延伸接近中央，先自動縮窄，仍會碰撞則暫時隱藏。
    public static func topCenteredLayout(
        in display: IslandDisplay,
        expanded: Bool,
        mode: TopCapsuleMode,
        secondaryCount: Int = 0,
        leftMenuMaxX: CGFloat? = nil,
        idleWidth: CGFloat = 100
    ) -> TopCapsuleLayout? {
        guard display.usable else { return nil }
        let screen = display.screenFrame
        guard screen.width > 0, screen.height > 0 else { return nil }

        let barHeight = max(0, screen.maxY - display.visibleFrame.maxY)
        let topGap: CGFloat = 2
        let bottomGap: CGFloat = 2
        // 收合高度依實際選單列高度上下各留 2 pt（標準 24–25 pt 選單列約 20–21 pt，大選單列約 26–27 pt）。
        let collapsedHeight: CGFloat = barHeight >= 22 ? max(18, barHeight - topGap - bottomGap) : 20

        let clampedIdleWidth = min(140, max(84, idleWidth.isFinite ? idleWidth : 100))

        let targetWidth: CGFloat
        let targetHeight: CGFloat
        if expanded {
            switch mode {
            case .idle:
                // 展開閒置膠囊顯示桌面微儀表板（CPU／RAM／GPU／CPU 溫度／網速／電量＋四大快捷方塊）。
                targetWidth = 336
                targetHeight = 148
            case .music:
                targetWidth = 316
                targetHeight = 128
            case .timer:
                targetWidth = 316
                targetHeight = 112
            case .splitMusicTimer:
                // 雙活動展開堆疊（借鏡 ControlCenter LiveActivityModuleStackView）：同時顯示音樂控制與倒數計時。
                targetWidth = 324
                targetHeight = 176
            case .shelf:
                // 檔案暫存托盤展開卡片。
                targetWidth = 340
                targetHeight = 152
            case .clipboard:
                // 剪貼簿歷史展開卡片。
                targetWidth = 340
                targetHeight = 180
            case .audioOutputs:
                // CoreAudio 音訊輸出裝置切換、即時音量滑桿與麥克風靜音卡片。
                targetWidth = 332
                targetHeight = 194
            case .scratchpad:
                // 靈動島快速便條展開卡片。
                targetWidth = 340
                targetHeight = 176
            case .meeting:
                // 行事曆會議倒數與一鍵加入展開卡片。
                targetWidth = 316
                targetHeight = 116
            case .screenshot:
                // 即時截圖縮圖預覽與複製／AirDrop／加入托盤／移至垃圾桶卡片。
                targetWidth = 340
                targetHeight = 128
            case .face:
                // iPhone Face ID 風格圓角方形掃描卡片。
                targetWidth = 172
                targetHeight = 156
            case .activity:
                targetWidth = 316
                targetHeight = 108 + CGFloat(min(2, max(0, secondaryCount))) * 24
            }
        } else {
            targetHeight = collapsedHeight
            switch mode {
            case .idle:
                targetWidth = clampedIdleWidth
            case .music:
                targetWidth = 152
            case .timer:
                targetWidth = 160
            case .splitMusicTimer:
                // 雙活動收合態：左側音樂膠囊 + 6 pt 間距 + 右側圓形計時氣泡（對照 iPhone 0:52）。
                targetWidth = 186
            case .shelf:
                targetWidth = 164
            case .clipboard:
                targetWidth = 156
            case .audioOutputs:
                targetWidth = 156
            case .scratchpad:
                targetWidth = 156
            case .meeting:
                targetWidth = 172
            case .screenshot:
                targetWidth = 164
            case .face:
                targetWidth = 156
            case .activity:
                targetWidth = 210
            }
        }

        let height = min(screen.height, targetHeight)
        let clampedTargetWidth = min(screen.width, targetWidth)

        let leftMargin: CGFloat = 8
        let minCompactWidth: CGFloat = 56
        var finalWidth = clampedTargetWidth
        var hidden = false
        var compacted = false

        if !expanded, let leftMax = leftMenuMaxX, leftMax.isFinite {
            let availableWidth = floor((screen.midX - (leftMax + leftMargin)) * 2)
            if availableWidth < minCompactWidth {
                hidden = true
            } else if availableWidth < clampedTargetWidth {
                finalWidth = availableWidth
                compacted = true
            }
        }

        let x = (screen.midX - finalWidth / 2).rounded()
        let y = screen.maxY - height - topGap
        return TopCapsuleLayout(
            frame: CGRect(x: x, y: y, width: finalWidth, height: height),
            hiddenForLeftMenu: hidden,
            compactedForLeftMenu: compacted
        )
    }

    public static func topCenteredLayout(
        in display: IslandDisplay,
        expanded: Bool,
        hasActivity: Bool,
        secondaryCount: Int = 0,
        leftMenuMaxX: CGFloat? = nil
    ) -> TopCapsuleLayout? {
        topCenteredLayout(
            in: display,
            expanded: expanded,
            mode: hasActivity ? .activity : .idle,
            secondaryCount: secondaryCount,
            leftMenuMaxX: leftMenuMaxX
        )
    }
}
