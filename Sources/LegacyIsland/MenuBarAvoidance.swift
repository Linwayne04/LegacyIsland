#if os(macOS)
import AppKit
import ApplicationServices
import CoreGraphics

// 透過輔助使用介面讀取目前前景 App 左側選單列最右端的 X 座標（螢幕全域點數）。
// 未授與輔助使用權限時安全返回 nil，不強制跳出系統對話框。
final class LeftMenuMonitor {
    var hasPermission: Bool { AXIsProcessTrusted() }

    // 使用者主動點選選單項目時，才請求系統開啟輔助使用權限提示。
    func requestPermissionPrompt() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    // 回傳前景 App 選單列最右邊項目的 maxX（對應 AppKit 螢幕 X 座標）；無法讀取時為 nil。
    func frontmostMenuMaxX(in screenFrame: CGRect) -> CGFloat? {
        guard AXIsProcessTrusted(),
              let frontApp = NSWorkspace.shared.frontmostApplication else { return nil }
        let appElement = AXUIElementCreateApplication(frontApp.processIdentifier)
        var menuBarRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXMenuBarAttribute as CFString, &menuBarRef) == .success,
              let menuBar = menuBarRef else { return nil }

        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(menuBar as! AXUIElement, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement], !children.isEmpty else { return nil }

        var maxX: CGFloat?
        for item in children {
            var posRef: CFTypeRef?
            var sizeRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(item, kAXPositionAttribute as CFString, &posRef) == .success,
                  AXUIElementCopyAttributeValue(item, kAXSizeAttribute as CFString, &sizeRef) == .success,
                  let posVal = posRef, let sizeVal = sizeRef else { continue }
            var pos = CGPoint.zero
            var size = CGSize.zero
            guard AXValueGetValue(posVal as! AXValue, .cgPoint, &pos),
                  AXValueGetValue(sizeVal as! AXValue, .cgSize, &size),
                  size.width > 0 else { continue }
            // 僅計算落在目標螢幕水平範圍內的左側 App 選單項目。
            let itemMaxX = pos.x + size.width
            if pos.x >= screenFrame.minX - 1 && itemMaxX <= screenFrame.maxX + 1 {
                maxX = max(maxX ?? itemMaxX, itemMaxX)
            }
        }
        return maxX
    }
}

// 右側狀態列圖示收合器（Hidden Bar / Ice 原理，並借鏡 ControlCenter 自動重收合機制）：
// 透過一組「展開／收合按鈕」與「可伸長分隔項」，把使用者拖到分隔項左側的不常用圖示推離可視區域，
// 避免右側狀態圖示撞進中央膠囊。展開檢視後可於 8 秒後自動重新收合。
final class RightMenuBarCollapser: NSObject {
    private static let collapsedKey = "LegacyIsland.RightMenuBarCollapsed"
    private let toggleItem: NSStatusItem
    private let spacerItem: NSStatusItem
    private var recollapseWorkItem: DispatchWorkItem?
    var autoRecollapseEnabled: Bool
    var autoRecollapseDelay: TimeInterval
    private(set) var isCollapsed: Bool

    init(autoRecollapseEnabled: Bool = true, autoRecollapseDelay: TimeInterval = 8.0) {
        self.autoRecollapseEnabled = autoRecollapseEnabled
        self.autoRecollapseDelay = autoRecollapseDelay
        isCollapsed = UserDefaults.standard.bool(forKey: Self.collapsedKey)
        // 先建立按鈕（靠右），再建立分隔項（靠左）；使用者可按住 Command 將圖示拖至分隔線左側。
        toggleItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        toggleItem.autosaveName = "LegacyIsland.RightCollapseToggle"
        spacerItem = NSStatusBar.system.statusItem(withLength: 10)
        spacerItem.autosaveName = "LegacyIsland.RightCollapseSpacer"
        super.init()

        if let btn = toggleItem.button {
            btn.target = self
            btn.action = #selector(toggle)
            btn.toolTip = "收合／展開左側的狀態列圖示（按住 ⌘ 拖曳圖示至分隔線左側）"
        }
        if let sbtn = spacerItem.button {
            sbtn.title = "│"
            sbtn.font = NSFont.systemFont(ofSize: 11, weight: .light)
            sbtn.appearsDisabled = true
            sbtn.toolTip = "LegacyIsland 分隔線：拖至此線左側的圖示會被收合"
        }
        applyState()
    }

    @objc func toggle() {
        isCollapsed.toggle()
        UserDefaults.standard.set(isCollapsed, forKey: Self.collapsedKey)
        applyState()
        scheduleAutoRecollapseIfNeeded()
    }

    func setCollapsed(_ collapsed: Bool) {
        guard isCollapsed != collapsed else { return }
        isCollapsed = collapsed
        UserDefaults.standard.set(isCollapsed, forKey: Self.collapsedKey)
        applyState()
        scheduleAutoRecollapseIfNeeded()
    }

    func cancelAutoRecollapse() {
        recollapseWorkItem?.cancel()
        recollapseWorkItem = nil
    }

    private func scheduleAutoRecollapseIfNeeded() {
        cancelAutoRecollapse()
        guard autoRecollapseEnabled && !isCollapsed else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.autoRecollapseEnabled, !self.isCollapsed else { return }
            self.setCollapsed(true)
        }
        recollapseWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(2.0, autoRecollapseDelay), execute: work)
    }

    private func applyState() {
        if isCollapsed {
            // 展開至極大寬度，將分隔線左側的狀態列圖示推出畫面，遠離中央膠囊。
            spacerItem.length = 10000
            spacerItem.button?.title = ""
            toggleItem.button?.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "展開右側圖示")
        } else {
            spacerItem.length = 12
            spacerItem.button?.title = "│"
            toggleItem.button?.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "收合右側圖示")
        }
    }
}
#endif
