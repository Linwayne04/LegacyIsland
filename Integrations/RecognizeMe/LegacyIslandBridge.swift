import Foundation

// 可直接加入上游 RecognizeMe 的 app target；僅傳送非敏感狀態。
// 不依賴 LegacyIsland 套件，也不變更原有防欺騙、Keychain 或解鎖判斷。
public enum LegacyIslandBridge {
    public enum Phase: String { case preparing, enrolling, scanning, candidate, rejected, timeout, stopped, error }
    public static func publish(_ phase: Phase, progress: Double? = nil) {
        guard progress.map({ $0.isFinite && (0...1).contains($0) }) ?? true else { return }
        var payload: [String: Any] = ["version": 1, "phase": phase.rawValue]
        if let progress = progress { payload["progress"] = progress }
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        #if os(macOS)
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("local.legacyisland.face.v1"), object: nil,
            userInfo: ["json": json], deliverImmediately: true)
        #endif
    }
}
