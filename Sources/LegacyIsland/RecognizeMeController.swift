#if os(macOS)
import AppKit
import Darwin
import Foundation
import IslandCore

// 本機移植版 RecognizeMe.app 接入控制器：
// 僅負責偵測安裝／執行狀態、以標準參數喚起設定或註冊介面，以及發送測試用 UI 動效預覽；
// 絕不接觸 Keychain、密碼或生物特徵模板。
final class RecognizeMeController {
    static let bundleIdentifier = "ryo.RecognizeMe"

    var installedAppURL: URL? {
        let candidates: [URL] = [
            URL(fileURLWithPath: "/Applications/RecognizeMe.app"),
            URL(fileURLWithPath: (NSHomeDirectory() as NSString).appendingPathComponent("Applications/RecognizeMe.app")),
            Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("RecognizeMe.app")
        ]
        let fm = FileManager.default
        return candidates.first { url in
            fm.fileExists(atPath: url.appendingPathComponent("Contents/MacOS/RecognizeMe").path)
        }
    }

    var installedPrefPaneURL: URL? {
        let baseHome: String
        if geteuid() == 0, let console = consoleUserHome() {
            baseHome = console
        } else {
            baseHome = NSHomeDirectory()
        }
        let candidates: [URL] = [
            URL(fileURLWithPath: "/Library/PreferencePanes/RecognizeMe.prefPane"),
            URL(fileURLWithPath: (baseHome as NSString).appendingPathComponent("Library/PreferencePanes/RecognizeMe.prefPane")),
            Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("RecognizeMe.prefPane")
        ]
        let fm = FileManager.default
        return candidates.first { fm.fileExists(atPath: $0.path) }
    }

    private func consoleUserHome() -> String? {
        var st = stat()
        guard stat("/dev/console", &st) == 0,
              let pw = getpwuid(st.st_uid),
              let dir = pw.pointee.pw_dir else { return nil }
        return String(cString: dir)
    }

    var isInstalled: Bool { installedAppURL != nil }
    var isPrefPaneInstalled: Bool { installedPrefPaneURL != nil }

    var isRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == Self.bundleIdentifier }
    }

    @discardableResult
    func launch(arguments: [String]) -> Bool {
        guard let appURL = installedAppURL else { return false }
        let execURL = appURL.appendingPathComponent("Contents/MacOS/RecognizeMe")
        let task = Process()
        task.executableURL = execURL
        task.arguments = arguments
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    func startBackgroundAgent() -> Bool {
        if isRunning { return true }
        return launch(arguments: ["--background"])
    }

    @discardableResult
    func openPrefPane() -> Bool {
        guard let url = installedPrefPaneURL else { return false }
        return NSWorkspace.shared.open(url)
    }

    @discardableResult
    func openSetup() -> Bool {
        launch(arguments: ["--open-setup"])
    }

    @discardableResult
    func openEnrollment() -> Bool {
        launch(arguments: ["--open-enrollment"])
    }

    @discardableResult
    func openAddAlternate() -> Bool {
        launch(arguments: ["--open-add-alternate"])
    }

    func stopAgent() {
        for app in NSWorkspace.shared.runningApplications where app.bundleIdentifier == Self.bundleIdentifier {
            app.terminate()
        }
    }

    // 觸發一輪純展示用的 Face ID 靈動島動效預覽（不開攝影機、不觸發認證）。
    func runPreviewSequence(publish: @escaping (FaceEvent) -> Void) {
        let steps: [(TimeInterval, FaceEvent)] = [
            (0.0, FaceEvent(phase: .preparing)),
            (0.6, FaceEvent(phase: .scanning)),
            (1.4, FaceEvent(phase: .enrolling, progress: 0.45)),
            (2.0, FaceEvent(phase: .enrolling, progress: 0.92)),
            (2.6, FaceEvent(phase: .candidate, progress: 1.0)),
            (4.2, FaceEvent(phase: .stopped))
        ]
        for (delay, event) in steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                publish(event)
            }
        }
    }
}
#endif
