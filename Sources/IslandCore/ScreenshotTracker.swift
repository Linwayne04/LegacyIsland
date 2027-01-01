import Foundation

// 單一截圖檔案快照（供截圖偵測純邏輯單元測試）。
public struct ScreenshotFileEntry: Equatable {
    public let path: String
    public let name: String
    public let sizeBytes: Int64
    public let modifiedAgeSeconds: TimeInterval?
    public let isScreenCaptureMetadata: Bool

    public init(
        path: String,
        name: String,
        sizeBytes: Int64,
        modifiedAgeSeconds: TimeInterval? = nil,
        isScreenCaptureMetadata: Bool = false
    ) {
        self.path = path
        self.name = name
        self.sizeBytes = max(0, sizeBytes)
        self.modifiedAgeSeconds = modifiedAgeSeconds
        self.isScreenCaptureMetadata = isScreenCaptureMetadata
    }

    // 判斷是否為 macOS 原生截圖檔（支援中／英／日預設檔名前綴與 kMDItemIsScreenCapture 擴充屬性）。
    public var looksLikeScreenshot: Bool {
        guard !name.hasPrefix(".") else { return false }
        let lower = name.lowercased()
        let imageExts = [".png", ".jpg", ".jpeg", ".heic", ".tiff", ".webp"]
        guard imageExts.contains(where: { lower.hasSuffix($0) }) else { return false }
        if isScreenCaptureMetadata { return true }
        let prefixes = ["截圖 ", "螢幕快照 ", "截屏 ", "screenshot ", "screen shot ", "スクリーンショット "]
        return prefixes.contains(where: { lower.hasPrefix($0) })
    }
}

// 追蹤 macOS 截圖資料夾的新截圖事件：首次掃描僅建基線，之後只要出現新的原生截圖即回報一次。
public struct ScreenshotTracker {
    private var hasBaseline = false
    private var knownPaths: Set<String> = []

    public init() {}

    public mutating func update(entries: [ScreenshotFileEntry]) -> ScreenshotFileEntry? {
        let validShots = entries.filter { $0.looksLikeScreenshot && $0.sizeBytes > 0 }
        let currentPaths = Set(validShots.map(\.path))

        if !hasBaseline {
            knownPaths = currentPaths
            hasBaseline = true
            return nil
        }

        let newOnes = validShots.filter { entry in
            !knownPaths.contains(entry.path)
                && (entry.modifiedAgeSeconds.map { $0 <= 12.0 } ?? true)
        }
        knownPaths = currentPaths
        return newOnes.sorted { lhs, rhs in
            let la = lhs.modifiedAgeSeconds ?? 999
            let ra = rhs.modifiedAgeSeconds ?? 999
            if la != ra { return la < ra }
            return lhs.sizeBytes > rhs.sizeBytes
        }.first
    }
}
