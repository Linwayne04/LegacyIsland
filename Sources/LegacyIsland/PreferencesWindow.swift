#if os(macOS)
import AppKit
import SwiftUI

// 原生 macOS 分頁式偏好設定視窗：分四個頁籤整理外觀避讓、系統提示、效率工具與實驗性整合。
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
        win.setContentSize(NSSize(width: 510, height: 470))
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
        TabView {
            appearanceTab
                .tabItem { Label("外觀與操作", systemImage: "macwindow") }
            alertsTab
                .tabItem { Label("系統提示", systemImage: "bell.badge") }
            productivityTab
                .tabItem { Label("效率與計時", systemImage: "timer") }
            experimentalTab
                .tabItem { Label("實驗整合", systemImage: "faceid") }
        }
        .padding(16)
        .frame(width: 510, height: 470)
        .onAppear { refreshStatuses() }
    }

    private func refreshStatuses() {
        launchAtLogin = launchManager.isEnabled
        axTrusted = hasAccessibilityPermission()
        calendarAuthorized = hasCalendarPermission()
        rmInstalled = recognizeMe.isInstalled
        rmRunning = recognizeMe.isRunning
    }

    private var appearanceTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("膠囊外觀與選單列避讓").font(.headline)
                Group {
                    Toggle("最頂居中模式（嵌於選單列內）", isOn: $settings.topMenuBarMode)
                    HStack {
                        Text("閒置膠囊寬度：\(Int(settings.idleCapsuleWidth)) pt")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        Slider(value: $settings.idleCapsuleWidth, in: 84...140, step: 2)
                    }
                    Toggle("閒置展開顯示桌面微儀表板（CPU／RAM／GPU／溫度／網速／電量與四大快捷鈕）", isOn: $settings.showIdleDashboard)
                    Toggle("展開時點擊外部自動收合", isOn: $settings.clickOutsideToCollapse)
                    Toggle("滑鼠懸停膠囊預覽展開（Hover-to-Peek）", isOn: $settings.hoverToPeek)
                    Toggle("全螢幕影片／App 隱藏選單列時自動隱藏閒置膠囊", isOn: $settings.hideIdleInFullScreen)
                    Toggle("鎖定畫面顯示靈動島（螢幕保護程式時自動隱藏）", isOn: $settings.showOnLockScreen)
                }
                Divider()
                Group {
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
                Divider()
                Group {
                    Toggle("全域快捷鍵總開關", isOn: $settings.enableGlobalHotkeys)
                    Text("⌃⌥I 展開收合 · ⌃⌥S 托盤 · ⌃⌥T 計時 · ⌃⌥C 剪貼簿 · ⌃⌥A 音訊 · ⌃⌥M 靜音麥克風 · ⌃⌥N 便條 · ⌃⌥K 防休眠")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }
            .padding(8)
        }
    }

    private var alertsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                Text("macOS 原生系統 HUD 與監控").font(.headline)
                Group {
                    Toggle("音量、靜音與藍牙音訊連線（含耳機電量）", isOn: $settings.showAudioAlerts)
                    Toggle("內建螢幕亮度調節 HUD", isOn: $settings.showBrightnessAlerts)
                    Toggle("輸入法切換短駐提示（ABC／注音／拼音／自訂 IME）", isOn: $settings.showInputSourceHUD)
                    Toggle("Caps Lock 大寫鎖定切換提示", isOn: $settings.showCapsLockHUD)
                    Toggle("電源插拔充電與低電量（20% / 10%）", isOn: $settings.showBatteryAlerts)
                    Toggle("磁碟剩餘空間嚴重不足警告（< 5 GB）", isOn: $settings.showLowDiskAlert)
                }
                Group {
                    Toggle("瀏覽器下載進度環、暫停與完成提示（~/Downloads）", isOn: $settings.showDownloadAlerts)
                    Toggle("截圖即時預覽與一鍵複製／AirDrop（⇧⌘3 / ⇧⌘4）", isOn: $settings.showScreenshotAlerts)
                    Toggle("外接磁碟／DMG 掛載與退出提示", isOn: $settings.showVolumeMountAlerts)
                    Toggle("螢幕鏡像（AirPlay）與個人熱點提示", isOn: $settings.showConnectivityAlerts)
                    Toggle("Wi-Fi 網路連線與斷線切換", isOn: $settings.showWiFiAlerts)
                    Toggle("專注模式／勿擾模式切換", isOn: $settings.showFocusAlerts)
                    Toggle("螢幕解鎖確認與原生螢幕錄製紅點提示", isOn: $settings.showUnlockAlerts)
                    Toggle("原生螢幕錄製進行中紅點（獨立開關）", isOn: $settings.showScreenRecordingIndicator)
                }
                Divider()
                Toggle("行事曆會議倒數與一鍵加入視訊會議（EventKit）", isOn: $settings.showCalendarAlerts)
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
            .padding(8)
        }
    }

    private var productivityTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Group {
                    Text("效率工具").font(.headline)
                    Toggle("啟用剪貼簿歷史（自動過濾密碼管理器機敏內容）", isOn: $settings.enableClipboardHistory)
                    Text("快速便條（⌃⌥N）自動儲存於本機 Application Support，不會上傳雲端。")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)

                    Divider()
                    Text("倒數計時器與結束鈴聲").font(.headline)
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

                Group {
                    Divider()
                    Text("登入自啟與指令列工具").font(.headline)
                    Toggle("登入 macOS 時自動啟動 LegacyIsland", isOn: Binding(
                        get: { launchAtLogin },
                        set: { newValue in
                            _ = launchManager.setEnabled(newValue)
                            launchAtLogin = launchManager.isEnabled
                        }
                    ))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("islandctl 常用指令：").font(.subheadline).foregroundColor(.secondary)
                        Text("islandctl timer start 25m 番茄鐘 | islandctl audio | islandctl mic-mute | islandctl note")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                            .textSelection(.enabled)
                    }
                    HStack {
                        Spacer()
                        Button("回復全部預設設定") {
                            settings.resetToDefaults()
                        }
                    }
                }
            }
            .padding(8)
        }
    }

    private var experimentalTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("人臉辨識接入（RecognizeMe，選用）").font(.headline)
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
            Text("此模組完全獨立，不影響靈動島其他原生功能；未啟用時零背景資源消耗。")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            Spacer()
        }
        .padding(8)
    }
}
#endif
