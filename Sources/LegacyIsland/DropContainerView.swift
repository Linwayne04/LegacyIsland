#if os(macOS)
import AppKit

// 支援檔案拖放與透明區域點擊穿透的承載容器：
// 1. 畫布大於膠囊本體（提供彈簧過衝空間，絕不裁切圓角）；
// 2. 僅在目前膠囊作用區域（activeHitRect）攔截滑鼠事件，周圍透明區域完全穿透至下方選單列與視窗；
// 3. 拖曳檔案經過膠囊上方（含周邊感應區）自動觸發展開並接收檔案 URL。
final class DropTargetContainerView: NSView {
    var activeHitRect: CGRect = .zero
    var restrictHitTesting: Bool = true
    var onDragHoverChanged: ((Bool) -> Void)?
    var onFilesDropped: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard restrictHitTesting else { return super.hitTest(point) }
        guard !activeHitRect.isEmpty else { return nil }
        let local = convert(point, from: superview)
        guard activeHitRect.insetBy(dx: -4, dy: -4).contains(local) else {
            return nil
        }
        return super.hitTest(point)
    }

    private func extractFileURLs(from info: NSDraggingInfo) -> [URL] {
        let classes: [AnyClass] = [NSURL.self]
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (info.draggingPasteboard.readObjects(forClasses: classes, options: options) as? [URL]) ?? []
    }

    private func isInsideDropZone(_ sender: NSDraggingInfo) -> Bool {
        guard !restrictHitTesting || !activeHitRect.isEmpty else { return false }
        let local = convert(sender.draggingLocation, from: nil)
        let zone = restrictHitTesting ? activeHitRect.insetBy(dx: -28, dy: -16) : bounds
        return zone.contains(local)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !extractFileURLs(from: sender).isEmpty else { return [] }
        if isInsideDropZone(sender) {
            onDragHoverChanged?(true)
            return .copy
        }
        return []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !extractFileURLs(from: sender).isEmpty else { return [] }
        let inside = isInsideDropZone(sender)
        onDragHoverChanged?(inside)
        return inside ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDragHoverChanged?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onDragHoverChanged?(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = extractFileURLs(from: sender)
        let inside = isInsideDropZone(sender)
        onDragHoverChanged?(false)
        guard inside, !urls.isEmpty else { return false }
        onFilesDropped?(urls)
        return true
    }
}
#endif
