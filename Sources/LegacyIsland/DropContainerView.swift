#if os(macOS)
import AppKit

// 支援檔案拖放的承載容器：當使用者把 Finder 檔案拖移到膠囊上時自動觸發展開並接收檔案 URL。
final class DropTargetContainerView: NSView {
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

    private func extractFileURLs(from info: NSDraggingInfo) -> [URL] {
        let classes: [AnyClass] = [NSURL.self]
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (info.draggingPasteboard.readObjects(forClasses: classes, options: options) as? [URL]) ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !extractFileURLs(from: sender).isEmpty else { return [] }
        onDragHoverChanged?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        return extractFileURLs(from: sender).isEmpty ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDragHoverChanged?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onDragHoverChanged?(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = extractFileURLs(from: sender)
        onDragHoverChanged?(false)
        guard !urls.isEmpty else { return false }
        onFilesDropped?(urls)
        return true
    }
}
#endif
