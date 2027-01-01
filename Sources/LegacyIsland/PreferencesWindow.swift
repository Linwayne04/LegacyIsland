#if os(macOS)
import AppKit
import SwiftUI

// 原生 macOS 偏好設定視窗：集中調整外觀避讓、系統原生提示、人臉辨識接入、計時器試聽與登入自啟。
final class PreferencesWindowController: NSWindowController {
    init(
        settings: IslandSettings,
        launchManager: LaunchAtLoginManager,
        recognizeMe: RecognizeMeController,
        hasAccessibilityPermission: @escaping () -> Bool,
        onRequestAccessibility: @escaping () -> Void,
        hasCalendarPermission: @escaping () -> Bool,
        onRequestCalendarAccess: @escaping (@escaping (Bool) -> Void) -> Void,
        onPreviewAlarmTone: @escaping (AlarmTone) -> Void,
        onPreviewFaceID: @escaping () -> Void
    ) {
        let view = PreferencesView(
            settings: settings,
            launchManager: launchManager,
            recognizeMe: recognizeMe,
            hasAccessibilityPermission: hasAccessibilityPermission,
            onRequestAccessibility: onRequestAccessibility,
            hasCalendarPermission: hasCalendarPermission,
            onRequestCalendarAccess: onRequestCalendarAccess,
            onPreviewAlarmTone: onPreviewAlarmTone,
            onPreviewFaceID: onPreviewFaceID
        )
        let host = NSHostingController(rootView: view)
        let win = NSWindow(contentViewController: host)
        win.title = "LegacyIsland 偏好設定"
        win.styleMask = [.titled, .closable, .miniaturizable]
        win.setContentSize(NSSize(width: 480, height: 580))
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
    let recognizeMe: RecognizeMeController
    let hasAccessibilityPermission: () -> Bool
    let onRequestAccessibility: () -> Void
    let hasCalendarPermission: () -> Bool
    let onRequestCalendarAccess: (@escaping (Bool) -> Void) -> Void
    let onPreviewAlarmTone: (AlarmTone) -> Void
    let onPreviewFaceID: () -> Void

    @State private var launchAtLogin: Bool = false
    @State private var axTrusted: Bool = false
    @State private var calendarAuthorized: Bool = false
    @State private var rmInstalled: Bool = false
    @State private var rmRunning: Bool = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                layoutSection
                Divider()
                faceIDSection
                Divider()
                alertsSection
                Divider()
                timerSection
                Divider()
                startupSection
            }
            .padding(20)
        }
        .frame(width: 480, height: 580)
        .onAppear { refreshStatuses() }
    }

    private func refreshStatuses() {
        launchAtLogin = launchManager.isEnabled
        axTrusted = hasAccessibilityPermission()
        calendarAuthorized = hasCalendarPermission()
        rmInstalled = recognizeMe.isInstalled
        rmRunning = recognizeMe.isRunning
    }

    private var layoutSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("外觀與選單列避讓").font(.headline)
            Group {
                Toggle("最頂居中模式（嵌於選單列內）", isOn: $settings.topMenuBarMode)
                HStack {
                    Text("閒置膠囊寬度：\(Int(settings.idleCapsuleWidth)) pt")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Slider(value: $settings.idleCapsuleWidth, in: 84...140, step: 2)
                }
                Toggle("閒置展開顯示桌面微儀表板（電池／CPU／快捷鈕）", isOn: $settings.showIdleDashboard)
                Toggle("啟用剪貼簿歷史（自動跳過密碼管理器機敏項目）", isOn: $settings.enableClipboardHistory)
            }
            Group {
                Toggle("展開時點擊外部自動收合", isOn: $settings.clickOutsideToCollapse)
                Toggle("滑鼠懸停膠囊預覽展開（Hover-to-Peek）", isOn: $settings.hoverToPeek)
                Toggle("全域快捷鍵（⌃⌥I 展開、S 托盤、T 計時、C 剪貼、A 音訊、M 麥克風、N 便條、K 防休眠）", isOn: $settings.enableGlobalHotkeys)
                Toggle("右側狀態圖示展開後自動重收合", isOn: $settings.autoRecollapseRightBar)
            }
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

    private var faceIDSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("人臉辨識接入（RecognizeMe）").font(.headline)
            HStack(spacing: 8) {
                Circle()
                    .fill(rmRunning ? Color.green : (rmInstalled ? Color.orange : Color.red))
                    .frame(width: 8, height: 8)
                Text(rmRunning ? "RecognizeMe 背景服務執行中" : (rmInstalled ? "RecognizeMe 已安裝（未啟動）" : "未偵測到 RecognizeMe.app"))
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                Spacer()
                Button("重新整理") { refreshStatuses() }
            }
            HStack(spacing: 8) {
                Button("系統偏好設定面板") {
                    _ = recognizeMe.openPrefPane()
                }
                .disabled(!recognizeMe.isPrefPaneInstalled)

                Button("設定／註冊人臉") {
                    _ = recognizeMe.openSetup()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { refreshStatuses() }
                }
                .disabled(!rmInstalled)

                Button(rmRunning ? "停止服務" : "啟動服務") {
                    if rmRunning {
                        recognizeMe.stopAgent()
                    } else {
                        _ = recognizeMe.startBackgroundAgent()
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { refreshStatuses() }
                }
                .disabled(!rmInstalled)

                Button("預覽動效") {
                    onPreviewFaceID()
                }
            }
        }
    }

    private var alertsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("macOS 原生系統提示").font(.headline)
            Group {
                Toggle("音量、靜音與藍牙音訊連線（含耳機電量）", isOn: $settings.showAudioAlerts)
                Toggle("內建螢幕亮度調節 HUD", isOn: $settings.showBrightnessAlerts)
                Toggle("電源插拔充電與低電量（20% / 10%）", isOn: $settings.showBatteryAlerts)
                Toggle("瀏覽器下載速率與完成提示（~/Downloads）", isOn: $settings.showDownloadAlerts)
                Toggle("外接磁碟／DMG 掛載與退出提示", isOn: $settings.showVolumeMountAlerts)
            }
            Group {
                Toggle("螢幕鏡像（AirPlay）與個人熱點提示", isOn: $settings.showConnectivityAlerts)
                Toggle("Wi-Fi 網路連線與斷線切換", isOn: $settings.showWiFiAlerts)
                Toggle("專注模式／勿擾模式切換", isOn: $settings.showFocusAlerts)
                Toggle("螢幕解鎖確認提示", isOn: $settings.showUnlockAlerts)
                Toggle("原生螢幕錄製進行中紅點提示", isOn: $settings.showScreenRecordingIndicator)
                Toggle("行事曆會議倒數與一鍵加入視訊會議", isOn: $settings.showCalendarAlerts)
            }
            if settings.showCalendarAlerts {
                HStack(spacing: 8) {
                    Circle()
                        .fill(calendarAuthorized ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(calendarAuthorized ? "行事曆權限：已授權" : "行事曆權限：尚未授權（點擊後才會請求系統授權）")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button(calendarAuthorized ? "重新檢查" : "授權行事曆") {
                        if calendarAuthorized {
                            calendarAuthorized = hasCalendarPermission()
                        } else {
                            onRequestCalendarAccess { granted in
                                calendarAuthorized = granted
                            }
                        }
                    }
                }
            }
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
            HStack {
                Text("終端機快捷範例：islandctl timer start 25m 番茄鐘")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                    .textSelection(.enabled)
                Spacer()
                Button("回復預設設定") {
                    settings.resetToDefaults()
                }
            }
        }
    }
}
#endif
