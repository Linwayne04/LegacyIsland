#if os(macOS)
import AppKit
import SwiftUI

// 原生 macOS 偏好設定視窗：集中調整外觀避讓、系統原生提示、計時器鈴聲試聽與登入自啟。
final class PreferencesWindowController: NSWindowController {
    init(
        settings: IslandSettings,
        launchManager: LaunchAtLoginManager,
        hasAccessibilityPermission: @escaping () -> Bool,
        onRequestAccessibility: @escaping () -> Void,
        onPreviewAlarmTone: @escaping (AlarmTone) -> Void
    ) {
        let view = PreferencesView(
            settings: settings,
            launchManager: launchManager,
            hasAccessibilityPermission: hasAccessibilityPermission,
            onRequestAccessibility: onRequestAccessibility,
            onPreviewAlarmTone: onPreviewAlarmTone
        )
        let host = NSHostingController(rootView: view)
        let win = NSWindow(contentViewController: host)
        win.title = "LegacyIsland 偏好設定"
        win.styleMask = [.titled, .closable, .miniaturizable]
        win.setContentSize(NSSize(width: 460, height: 500))
        win.isReleasedWhenClosed = false
        win.center()
        super.init(window: win)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct PreferencesView: View {
    @ObservedObject var settings: IslandSettings
    let launchManager: LaunchAtLoginManager
    let hasAccessibilityPermission: () -> Bool
    let onRequestAccessibility: () -> Void
    let onPreviewAlarmTone: (AlarmTone) -> Void

    @State private var launchAtLogin: Bool = false
    @State private var axTrusted: Bool = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                layoutSection
                Divider()
                alertsSection
                Divider()
                timerSection
                Divider()
                startupSection
            }
            .padding(20)
        }
        .frame(width: 460, height: 500)
        .onAppear {
            launchAtLogin = launchManager.isEnabled
            axTrusted = hasAccessibilityPermission()
        }
    }

    private var layoutSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("外觀與選單列避讓").font(.headline)
            Toggle("最頂居中模式（嵌於選單列內）", isOn: $settings.topMenuBarMode)
            Toggle("右側狀態圖示展開後自動重收合", isOn: $settings.autoRecollapseRightBar)
            if settings.autoRecollapseRightBar {
                HStack {
                    Text("自動重收合延遲：\(Int(settings.autoRecollapseDelay)) 秒")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Slider(value: $settings.autoRecollapseDelay, in: 3...15, step: 1)
                }
            }
            HStack(spacing: 8) {
                Circle()
                    .fill(axTrusted ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                Text(axTrusted ? "左側選單避讓：已授權輔助使用" : "左側選單避讓：尚未授權輔助使用")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                Spacer()
                Button(axTrusted ? "重新檢查" : "前往授權") {
                    if !axTrusted { onRequestAccessibility() }
                    axTrusted = hasAccessibilityPermission()
                }
            }
        }
    }

    private var alertsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("macOS 原生系統提示").font(.headline)
            Toggle("音量、靜音與藍牙音訊連線", isOn: $settings.showAudioAlerts)
            Toggle("內建螢幕亮度調節 HUD", isOn: $settings.showBrightnessAlerts)
            Toggle("電源插拔充電與低電量（20% / 10%）", isOn: $settings.showBatteryAlerts)
            Toggle("Wi-Fi 網路連線與斷線切換", isOn: $settings.showWiFiAlerts)
            Toggle("專注模式／勿擾模式切換", isOn: $settings.showFocusAlerts)
            Toggle("螢幕解鎖確認提示", isOn: $settings.showUnlockAlerts)
            Toggle("原生螢幕錄製進行中紅點提示", isOn: $settings.showScreenRecordingIndicator)
        }
    }

    private var timerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("倒數計時器與鈴聲").font(.headline)
            HStack {
                Picker("計時結束鈴聲", selection: $settings.alarmTone) {
                    ForEach(AlarmTone.allCases) { tone in
                        Text(tone.title).tag(tone)
                    }
                }
                .labelsHidden()
                Button("試聽") {
                    onPreviewAlarmTone(settings.alarmTone)
                }
                .disabled(settings.alarmTone == .silent)
            }
        }
    }

    private var startupSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("啟動與指令列整合").font(.headline)
            Toggle("登入 macOS 時自動啟動 LegacyIsland", isOn: Binding(
                get: { launchAtLogin },
                set: { newValue in
                    _ = launchManager.setEnabled(newValue)
                    launchAtLogin = launchManager.isEnabled
                }
            ))
            Text("終端機快捷範例：islandctl timer start 25m 番茄鐘  |  islandctl toggle")
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.secondary)
                .textSelection(.enabled)
        }
    }
}
#endif
