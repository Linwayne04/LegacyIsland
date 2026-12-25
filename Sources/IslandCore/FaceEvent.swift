import Foundation

// 辨識事件與認證完全分離；此協定不包含憑證、臉部特徵或解鎖指令。
public struct FaceEvent: Codable, Equatable {
    public enum Phase: String, Codable { case preparing, enrolling, scanning, candidate, rejected, timeout, stopped, error }
    public let version: Int
    public let phase: Phase
    public let progress: Double?
    public init(phase: Phase, progress: Double? = nil) { version = 1; self.phase = phase; self.progress = progress }
    public var isValid: Bool {
        version == 1 && (progress.map { $0.isFinite && (0...1).contains($0) } ?? true)
    }
    public static let notification = Notification.Name("local.legacyisland.face.v1")
    // 不採用外部任意字串，也不把候選匹配表示成已完成系統認證。
    public var activity: Activity? {
        guard isValid, phase != .stopped else { return nil }
        let title: String
        switch phase {
        case .preparing: title = "準備攝影機"
        case .enrolling: title = "註冊人臉"
        case .scanning: title = "正在辨識人臉"
        case .candidate: title = "候選人臉匹配"
        case .rejected: title = "未通過測試"
        case .timeout: title = "辨識逾時"
        case .error: title = "辨識服務異常"
        case .stopped: return nil
        }
        return Activity(id: "face:external", kind: .face, title: title, detail: "外部辨識狀態 · 不代表系統認證", progress: progress, ttl: 5)
    }
}
