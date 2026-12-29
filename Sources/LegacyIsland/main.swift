#if os(macOS)
import AppKit
import CoreGraphics
import SwiftUI
import IOKit.ps
import IslandCore

// 不允許面板搶走前景應用程式的鍵盤焦點。
final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // 位置由 IslandPlacement 決定；不讓 AppKit 把面板推離瀏海區。
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

// 進入全螢幕時，系統會讓所有一般視窗跟著 Space 平移，公開的 collectionBehavior 與視窗層級都無法避免。
// 將面板放進本程序自建的獨立 Space 可固定在螢幕位置。此為 SkyLight 私有介面，不需關閉 SIP；
// 任何符號不存在時不做任何事，退回一般視窗行為。Space 隨本程序的連線結束而由系統回收。
final class FixedSpace {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, Int32) -> UInt64
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias Show = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindows = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32
    private let connection: Int32
    private let space: UInt64
    private let addWindows: AddWindows
    init?() {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let main = dlsym(handle, "SLSMainConnectionID"), let create = dlsym(handle, "SLSSpaceCreate"),
              let level = dlsym(handle, "SLSSpaceSetAbsoluteLevel"), let show = dlsym(handle, "SLSShowSpaces"),
              let add = dlsym(handle, "SLSSpaceAddWindowsAndRemoveFromSpaces") else { return nil }
        connection = unsafeBitCast(main, to: Connection.self)()
        space = unsafeBitCast(create, to: Create.self)(connection, 1, 0)
        guard space != 0 else { return nil }
        addWindows = unsafeBitCast(add, to: AddWindows.self)
        // 層級 0 與一般 Space 相同，展開的選單仍會顯示在膠囊上方，也不會蓋過鎖定畫面。
        _ = unsafeBitCast(level, to: SetLevel.self)(connection, space, 0)
        _ = unsafeBitCast(show, to: Show.self)(connection, [NSNumber(value: space)] as CFArray)
    }
    func pin(_ window: NSWindow) {
        guard window.windowNumber > 0 else { return }
        _ = addWindows(connection, space, [NSNumber(value: window.windowNumber)] as CFArray, 7)
    }
}

// 音樂播放動態波形（4 條高低律動音訊條）；系統啟用「減少動態效果」時維持靜態。
struct WaveformView: View {
    let active: Bool
    @State private var phase = false

    var body: some View {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        HStack(spacing: 2) {
            ForEach(0..<4, id: \.self) { idx in
                let heights: [CGFloat] = active
                    ? (phase ? [4, 11, 6, 10] : [10, 5, 12, 4])
                    : [4, 4, 4, 4]
                Capsule()
                    .fill(Color.white.opacity(active ? 0.9 : 0.45))
                    .frame(width: 2, height: heights[idx])
                    .animation(
                        active && !reduceMotion
                            ? Animation.easeInOut(duration: 0.36 + Double(idx) * 0.08).repeatForever(autoreverses: true)
                            : .default,
                        value: phase
                    )
            }
        }
        .frame(height: 12)
        .onAppear {
            if active && !reduceMotion { phase = true }
        }
        .onChange(of: active) { playing in
            phase = playing && !reduceMotion
        }
    }
}

struct IslandView: View {
    let activities: [Activity]
    private var activity: Activity? { activities.first }
    private var secondaryCount: Int { max(0, activities.count - 1) }
    let nowPlaying: NowPlayingState?
    let timerState: IslandTimer?
    let timerText: String
    let privacy: PrivacyState
    let expanded: Bool
    // 閒置面板位於實體瀏海後方時不畫指示點。
    var insideNotch = false
    // 所在顯示器的瀏海寬度；沒有瀏海時為 nil。
    var notchWidth: CGFloat?
    private var attached: Bool { notchWidth != nil && !insideNotch }
    let toggle: () -> Void
    let onPrevious: () -> Void
    let onPlayPause: () -> Void
    let onNext: () -> Void
    let onTimerTogglePause: () -> Void
    let onTimerCancel: () -> Void
    // 展開內容合併成一段朗讀文字，與畫面顯示的項目一致。
    private var spokenDetail: String {
        if let item = activity {
            var parts: [String] = []
            if let p = item.progress { parts.append("\(Int(p * 100))%") }
            if expanded {
                if !item.detail.isEmpty { parts.append(item.detail) }
                parts += activities.dropFirst().prefix(2).map(\.title)
            } else if secondaryCount > 0 { parts.append("另有 \(secondaryCount) 項活動") }
            return parts.joined(separator: "，")
        }
        if let t = timerState {
            let state = t.isPaused ? "已暫停" : "倒數中"
            return "\(t.label) \(timerText)，\(state)"
        }
        if let np = nowPlaying {
            let state = np.isPlaying ? "播放中" : "已暫停"
            return np.artist.isEmpty ? "\(np.title)，\(state)" : "\(np.title) · \(np.artist)，\(state)"
        }
        if privacy.anyActive {
            var active: [String] = []
            if privacy.cameraActive { active.append("攝影機使用中") }
            if privacy.microphoneActive { active.append("麥克風使用中") }
            return active.joined(separator: "，")
        }
        return "目前沒有活動"
    }
    private func symbol(for kind: ActivityKind?) -> String {
        switch kind {
        case .face: return "faceid"
        case .research: return "waveform.path.ecg"
        case .agent: return "terminal"
        case .music: return "music.note"
        case .battery: return "battery.75"
        case .system: return "bell"
        case nil: return "circle.fill"
        }
    }
    @ViewBuilder
    private var privacyDots: some View {
        if privacy.anyActive {
            HStack(spacing: 3) {
                if privacy.cameraActive {
                    Circle().fill(Color.green).frame(width: 6, height: 6)
                }
                if privacy.microphoneActive {
                    Circle().fill(Color.orange).frame(width: 6, height: 6)
                }
            }
        }
    }
    @ViewBuilder
    private func artworkThumb(_ data: Data?, size: CGFloat) -> some View {
        if let data = data, let img = NSImage(data: data) {
            Image(nsImage: img)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size > 20 ? 8 : 4, style: .continuous))
        } else {
            Image(systemName: "music.note")
                .font(.system(size: size > 20 ? 18 : 11, weight: .semibold))
                .foregroundColor(.white.opacity(0.9))
                .frame(width: size, height: size)
                .background(Color.white.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: size > 20 ? 8 : 4, style: .continuous))
        }
    }
    @ViewBuilder
    private func activityContent(_ item: Activity) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol(for: item.kind)).font(.system(size: 14, weight: .medium)).foregroundColor(.white.opacity(0.9))
            Text(item.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 0)
            if secondaryCount > 0 { Text("+\(secondaryCount)").font(.system(size: 10, weight: .medium)).foregroundColor(.white.opacity(0.7)) }
            if let p = item.progress { Text("\(Int(p * 100))%").font(.system(size: 11, design: .monospaced)).foregroundColor(.white.opacity(0.75)) }
            privacyDots
        }
        if expanded {
            Text(item.detail.isEmpty ? "活動進行中" : item.detail).font(.system(size: 11)).foregroundColor(.white.opacity(0.75)).lineLimit(2)
            if let p = item.progress { ProgressView(value: p).progressViewStyle(LinearProgressViewStyle(tint: .white)) }
            // 次要活動只顯示摘要，不建立額外視窗或執行後端任務。
            ForEach(Array(activities.dropFirst().prefix(2)), id: \.id) { secondary in
                HStack(spacing: 6) {
                    Image(systemName: symbol(for: secondary.kind)).font(.system(size: 10))
                    Text(secondary.title).font(.system(size: 11)).lineLimit(1)
                    Spacer(minLength: 0)
                }.foregroundColor(.white.opacity(0.65))
            }
        }
    }

    @ViewBuilder
    private func nowPlayingContent(_ np: NowPlayingState) -> some View {
        if expanded {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    artworkThumb(np.artworkData, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(np.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        if !np.artist.isEmpty {
                            Text(np.artist).font(.system(size: 11)).foregroundColor(.white.opacity(0.68)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    WaveformView(active: np.isPlaying)
                    privacyDots
                }
                if let p = np.progress {
                    ProgressView(value: p)
                        .progressViewStyle(LinearProgressViewStyle(tint: .white))
                        .scaleEffect(x: 1, y: 0.75, anchor: .center)
                }
                HStack(spacing: 30) {
                    Spacer(minLength: 0)
                    Button(action: onPrevious) {
                        Image(systemName: "backward.fill").font(.system(size: 14))
                    }.buttonStyle(.plain)
                    Button(action: onPlayPause) {
                        Image(systemName: np.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 17))
                    }.buttonStyle(.plain)
                    Button(action: onNext) {
                        Image(systemName: "forward.fill").font(.system(size: 14))
                    }.buttonStyle(.plain)
                    Spacer(minLength: 0)
                }
                .foregroundColor(.white)
            }
        } else {
            // 參照 iPhone 靈動島音樂收合態：左側小專輯封面、中央留黑、右側動態波形（不硬塞歌名）。
            HStack(spacing: 0) {
                artworkThumb(np.artworkData, size: 15)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    WaveformView(active: np.isPlaying)
                    privacyDots
                }
            }
        }
    }

    @ViewBuilder
    private func timerContent(_ timer: IslandTimer) -> some View {
        let accent = Color.orange
        if expanded {
            HStack(spacing: 12) {
                HStack(spacing: 10) {
                    Button(action: onTimerTogglePause) {
                        ZStack {
                            Circle().fill(accent.opacity(0.24)).frame(width: 38, height: 38)
                            Image(systemName: timer.isPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(accent)
                        }
                    }.buttonStyle(.plain)
                    Button(action: onTimerCancel) {
                        ZStack {
                            Circle().fill(Color.white.opacity(0.18)).frame(width: 38, height: 38)
                            Image(systemName: "xmark")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.white)
                        }
                    }.buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(timer.isPaused ? "\(timer.label) · 已暫停" : timer.label)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(accent.opacity(0.85))
                    Text(timerText)
                        .font(.system(size: 26, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundColor(accent)
                }
            }
        } else {
            HStack(spacing: 0) {
                Image(systemName: timer.isPaused ? "pause.circle.fill" : "timer")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(accent)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Text(timerText)
                        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundColor(accent)
                    privacyDots
                }
            }
        }
    }

    @ViewBuilder
    private var idleContent: some View {
        HStack(spacing: 6) {
            Spacer(minLength: 0)
            if !insideNotch && !privacy.anyActive {
                Circle().fill(Color.white.opacity(0.24)).frame(width: 6, height: 6)
            }
            if expanded { Text("LegacyIsland").font(.system(size: 12, weight: .medium)) }
            privacyDots
            Spacer(minLength: 0)
        }
        if expanded {
            Text(privacy.anyActive ? spokenDetail : "目前沒有活動")
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.7))
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    var body: some View {
        let shape = IslandShape(notchWidth: notchWidth)
        let fillColor: Color = notchWidth == nil ? Color(red: 0.035, green: 0.035, blue: 0.045) : .black
        let isCompactPill = !expanded && activity == nil && (nowPlaying != nil || timerState != nil)
        let baseHPad: CGFloat = expanded ? 18 : (isCompactPill ? 8 : 12)
        let hPad: CGFloat = baseHPad + (attached && expanded ? IslandPlacement.flareWidth : 0)
        // 使用 ZStack 讓底層外形嚴格貼合視窗邊界，避免內容較高時把背景圓角撐出視窗遭裁切。
        ZStack {
            shape.fill(fillColor)
            VStack(alignment: .leading, spacing: 8) {
                if let item = activity {
                    activityContent(item)
                } else if let timer = timerState {
                    timerContent(timer)
                } else if let np = nowPlaying {
                    nowPlayingContent(np)
                } else {
                    idleContent
                }
            }
            .padding(.horizontal, hPad)
            .padding(.vertical, expanded ? 14 : 0)
            .padding(.top, attached ? IslandPlacement.neckHeight : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundColor(.white)
        // 縮小過程中，文字不得超出外形。
        .clipShape(shape)
        .contentShape(shape)
        .onTapGesture(perform: toggle)
        // onTapGesture 不會提供輔助使用動作，須另外宣告，VoiceOver 才能展開或收合。
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(activity?.title ?? timerState?.label ?? nowPlaying?.title ?? "LegacyIsland")
        .accessibilityValue(spokenDetail)
        .accessibilityHint(expanded ? "收合" : "展開")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { toggle() }
    }
}

// 電池資料只從 IOKit 讀取。桌機或未驅動電池時安全返回 nil。
struct BatteryState: Equatable {
    let percent: Int
    let ac: Bool
    static func read() -> BatteryState? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let data = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let capacity = data[kIOPSCurrentCapacityKey] as? Int,
                  let max = data[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return BatteryState(percent: min(100, Swift.max(0, Int(Double(capacity) / Double(max) * 100))), ac: (data[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue)
        }
        return nil
    }
}

final class Controller: NSObject, NSApplicationDelegate {
    private var store = ActivityStore()
    private var displayed: [Activity] = []
    private var nowPlaying: NowPlayingState?
    private var activeTimer: IslandTimer?
    private var lastTimerText = ""
    private var alarmSound: NSSound?
    private var lastMediaPoll: TimeInterval = 0
    private var privacy: PrivacyState = .inactive
    private var lastAudio: AudioOutputSnapshot?
    private var expanded = false
    private var panel: IslandPanel!
    private var host: NSHostingView<IslandView>!
    private var status: NSStatusItem!
    private var rightCollapser: RightMenuBarCollapser!
    private let leftMenuMonitor = LeftMenuMonitor()
    private let privacyMonitor = PrivacyMonitor()
    private let audioMonitor = SystemAudioMonitor()
    private var nowPlayingMonitor: NowPlayingMonitor!
    private let fixedSpace = FixedSpace()
    private var timer: Timer?
    private var battery: BatteryState?
    private var lastBatteryPoll: TimeInterval = 0
    private var sessionActive = true
    private var sleeping = false
    private var foregroundSession = true
    private var hiddenByUser = false
    // 無原生瀏海螢幕預設啟用「最頂居中（選單列內）＋左右避讓」模式。
    private var topMenuBarMode = true
    private var lastLeftMenuMaxX: CGFloat?
    // 僅在系統主要顯示器暫時無法匹配時使用上一個有效 ID。
    private var lastDisplayID: UInt32?
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        panel = IslandPanel(contentRect: NSRect(x: 0, y: 0, width: 110, height: 32), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        // 高於系統選單列（statusWindow = 25）一層，讓膠囊可穩固嵌在最頂端中央。
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        host = NSHostingView(rootView: IslandView(
            activities: [],
            nowPlaying: nil,
            timerState: nil,
            timerText: "",
            privacy: .inactive,
            expanded: false,
            toggle: { [weak self] in self?.toggle() },
            onPrevious: { [weak self] in self?.nowPlayingMonitor?.previousTrack() },
            onPlayPause: { [weak self] in self?.nowPlayingMonitor?.togglePlayPause() },
            onNext: { [weak self] in self?.nowPlayingMonitor?.nextTrack() },
            onTimerTogglePause: { [weak self] in self?.toggleTimerPause() },
            onTimerCancel: { [weak self] in self?.cancelTimer() }
        ))
        // 經一般 NSView 承載，避免 SwiftUI 內容的最小尺寸反過來撐高視窗，且關閉多餘裁切避免動畫時削去圓角。
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 22))
        container.wantsLayer = true
        container.layer?.masksToBounds = false
        host.frame = container.bounds; host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        panel.contentView = container
        setupMenu()
        rightCollapser = RightMenuBarCollapser()
        nowPlayingMonitor = NowPlayingMonitor { [weak self] state in
            guard let self = self else { return }
            self.nowPlaying = state
            self.render(animate: true)
        }
        privacy = privacyMonitor.read()
        lastAudio = audioMonitor.read()
        // 外部事件僅作 UI 顯示；認證、密碼與攝影機均不在此程序處理。
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(receive(_:)), name: Activity.notification, object: nil, suspensionBehavior: .drop)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(receiveFace(_:)), name: FaceEvent.notification, object: nil, suspensionBehavior: .drop)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(receiveResearch(_:)), name: ResearchEvent.notification, object: nil, suspensionBehavior: .drop)
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged(_:)), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(suspend(_:)), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(resume(_:)), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(suspend(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(resume(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(frontAppChanged(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        battery = BatteryState.read(); lastBatteryPoll = now
        render(animate: false)
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        timer?.tolerance = 0.15
    }
    private func setupMenu() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.autosaveName = "LegacyIsland.Main"
        status.button?.image = NSImage(systemSymbolName: "capsule", accessibilityDescription: "LegacyIsland")
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) { let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item) }
        add("顯示／隱藏靈動島", #selector(toggleVisibility))
        add("展開／收合", #selector(toggle))
        add("切換最頂居中模式", #selector(toggleTopMenuBarMode))
        add("收合／展開右側狀態圖示", #selector(toggleRightCollapse))
        add("檢查左側選單避讓權限（輔助使用）", #selector(requestAccessibilityPermission))
        add("重新定位至主要顯示器", #selector(moveToMainDisplay))
        menu.addItem(.separator())
        let timerMenu = NSMenu()
        func addTimer(_ title: String, _ action: Selector) { let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self; timerMenu.addItem(item) }
        addTimer("1 分鐘", #selector(startTimer1m))
        addTimer("5 分鐘", #selector(startTimer5m))
        addTimer("15 分鐘", #selector(startTimer15m))
        addTimer("25 分鐘（番茄鐘）", #selector(startTimer25m))
        timerMenu.addItem(.separator())
        addTimer("暫停／繼續計時", #selector(toggleTimerPause))
        addTimer("取消計時器", #selector(cancelTimer))
        let timerRoot = NSMenuItem(title: "倒數計時器", action: nil, keyEquivalent: "")
        timerRoot.submenu = timerMenu
        menu.addItem(timerRoot)
        menu.addItem(.separator())
        add("示範：人臉掃描（模擬）", #selector(demoFace))
        add("示範：AI 任務（模擬）", #selector(demoAgent))
        add("示範：音樂（模擬）", #selector(demoMusic))
        add("讀取電池", #selector(showBattery))
        add("清除活動", #selector(clearActivities))
        menu.addItem(.separator())
        add("結束 LegacyIsland", #selector(quit))
        status.menu = menu
    }
    private func submit(_ a: Activity) {
        guard sessionActive, store.submit(a, now: now) else { return }
        updateDisplay()
    }
    @objc private func receive(_ note: Notification) {
        guard let payload = note.userInfo?["json"] as? String, payload.utf8.count <= 4096,
              let a = try? JSONDecoder().decode(Activity.self, from: Data(payload.utf8)), a.isValid, a.id.utf8.count <= 119 else { return }
        // 外部來源可被同帳號其他程序模仿，強制標示為外部活動；不呈現解鎖成功圖示。
        submit(Activity(id: "external:" + a.id, kind: a.kind, title: "外部 · " + String(a.title.prefix(74)), detail: "外部事件 · " + String(a.detail.prefix(110)), progress: a.progress, ttl: a.ttl))
    }
    // 固定格式的人臉活動；同帳號通知可能遭仿冒，只作顯示。
    @objc private func receiveFace(_ note: Notification) {
        guard sessionActive, let payload = note.userInfo?["json"] as? String,
              payload.utf8.count <= 512,
              let event = try? JSONDecoder().decode(FaceEvent.self, from: Data(payload.utf8)), event.isValid else { return }
        if event.phase == .stopped { store.remove("face:external"); updateDisplay(); return }
        if let activity = event.activity { submit(activity) }
    }
    // 研究通道獨立，且不接受外部任意文案或認證結果。
    @objc private func receiveResearch(_ note: Notification) {
        guard sessionActive, let payload = note.userInfo?["json"] as? String,
              payload.utf8.count <= 512,
              let event = try? JSONDecoder().decode(ResearchEvent.self, from: Data(payload.utf8)), event.isValid else { return }
        if event.phase == .stopped { store.remove(ResearchEvent.activityID); updateDisplay(); return }
        if let activity = event.activity { submit(activity) }
    }
    private func updateDisplay() {
        let next = store.snapshot(now: now)
        if displayed != next { displayed = next; render(animate: true) }
    }
    private func tick() {
        guard sessionActive else { return }
        // 拓撲通知可能先於 NSScreen 更新；主要顯示器重新可見時自動補定位。
        let primaryID = CGMainDisplayID()
        if !hiddenByUser, lastDisplayID != primaryID,
           NSScreen.screens.contains(where: { displayID($0) == primaryID }) {
            render(animate: false)
        }
        updateDisplay()
        // 播放中或缺少封面時定期刷新 MediaRemote，同步播放進度與延遲載入的封面。
        if now - lastMediaPoll >= 2 {
            lastMediaPoll = now
            if let np = nowPlaying, np.isPlaying || np.artworkData == nil {
                nowPlayingMonitor?.refresh()
            }
        }
        // 更新倒數計時器並於結束時播放 macOS 原生 Radar 計時器鬧鈴（點擊靈動島或 12 秒後自動停止）。
        if let t = activeTimer {
            if t.isFinished(now: now) {
                activeTimer = nil
                lastTimerText = ""
                expanded = false
                playTimerAlarm()
                submit(Activity(id: "timer-done", kind: .system, title: "\(t.label)完成", detail: "點擊靈動島停止響鈴", ttl: 12))
                render(animate: true)
            } else {
                let text = t.formattedRemaining(now: now)
                if text != lastTimerText {
                    lastTimerText = text
                    render(animate: false)
                }
            }
        }
        // 監測攝影機／麥克風使用狀態，即時更新隱私指示燈。
        let nextPrivacy = privacyMonitor.read()
        if nextPrivacy != privacy {
            privacy = nextPrivacy
            render(animate: false)
        }
        // 監測 macOS 原生音訊輸出切換（藍牙耳機連線）、靜音與音量變化。
        if let audio = audioMonitor.read() {
            if let prev = lastAudio {
                if audio.deviceID != prev.deviceID && audio.isBluetooth {
                    submit(Activity(id: "bt-audio", kind: .system, title: audio.deviceName, detail: "藍牙音訊已連線", ttl: 4))
                } else if audio.isMuted != prev.isMuted {
                    submit(Activity(id: "audio-mute", kind: .system, title: audio.isMuted ? "已靜音" : "取消靜音", detail: audio.deviceName, ttl: 2.5))
                } else if let v = audio.volume, let pv = prev.volume, abs(v - pv) >= 0.02 {
                    submit(Activity(id: "audio-vol", kind: .system, title: "音量", detail: audio.deviceName, progress: Double(v), ttl: 2.2))
                }
            }
            lastAudio = audio
        }
        // 定期檢查前景 App 左側選單寬度是否改變（例如切換視窗或文件導致選單增減）。
        if topMenuBarMode, let screen = NSScreen.main {
            let nextMaxX = leftMenuMonitor.frontmostMenuMaxX(in: screen.frame)
            if nextMaxX != lastLeftMenuMaxX {
                lastLeftMenuMaxX = nextMaxX
                render(animate: true)
            }
        }
        if now - lastBatteryPoll >= 5 {
            lastBatteryPoll = now
            let next = BatteryState.read()
            if let next = next, let old = battery, old.ac != next.ac || (next.percent <= 20 && old.percent > 20) { show(next) }
            battery = next
        }
    }
    private func show(_ b: BatteryState) {
        submit(Activity(id: "battery", kind: .battery, title: b.ac ? "已接上電源" : "電池供電", detail: "目前電量 \(b.percent)%", progress: Double(b.percent) / 100, ttl: 6))
    }
    @objc private func showBattery() {
        if let b = BatteryState.read() { show(b) } else { submit(Activity(id: "battery", kind: .system, title: "無可用電池資訊", ttl: 5)) }
    }
    @objc private func demoFace() { submit(Activity(id: "demo-face", kind: .face, title: "人臉辨識（模擬）", detail: "RecognizeMe 介面事件示範，無認證功能", progress: 0.65, ttl: 8)) }
    @objc private func demoAgent() { submit(Activity(id: "demo-agent", kind: .agent, title: "Codex 建置（模擬）", detail: "正在執行測試", progress: 0.68, ttl: 20)) }
    @objc private func demoMusic() { submit(Activity(id: "demo-music", kind: .music, title: "音樂播放（模擬）", detail: "媒體資訊介面預覽", ttl: 20)) }
    private func playTimerAlarm() {
        stopTimerAlarm()
        // 優先使用 Apple 內建計時器預設鈴聲（Radar.m4r），其次回退 Beacon / Glass / beep。
        let candidates = [
            "/System/Library/PrivateFrameworks/ToneLibrary.framework/Versions/A/Resources/Ringtones/Radar.m4r",
            "/System/Library/PrivateFrameworks/ToneLibrary.framework/Versions/A/Resources/Ringtones/Beacon.m4r",
            "/System/Library/Sounds/Glass.aiff"
        ]
        for path in candidates {
            if FileManager.default.fileExists(atPath: path),
               let sound = NSSound(contentsOfFile: path, byReference: true) {
                sound.loops = true
                sound.play()
                alarmSound = sound
                DispatchQueue.main.asyncAfter(deadline: .now() + 12.0) { [weak self] in
                    self?.stopTimerAlarm()
                }
                return
            }
        }
        NSSound.beep()
    }
    private func stopTimerAlarm() {
        alarmSound?.stop()
        alarmSound = nil
    }
    private func startTimer(label: String, minutes: Int) {
        stopTimerAlarm()
        let t = IslandTimer(label: label, duration: TimeInterval(minutes * 60), now: now)
        activeTimer = t
        lastTimerText = t.formattedRemaining(now: now)
        render(animate: true)
    }
    @objc private func startTimer1m() { startTimer(label: "計時器", minutes: 1) }
    @objc private func startTimer5m() { startTimer(label: "計時器", minutes: 5) }
    @objc private func startTimer15m() { startTimer(label: "計時器", minutes: 15) }
    @objc private func startTimer25m() { startTimer(label: "番茄鐘", minutes: 25) }
    @objc private func toggleTimerPause() {
        guard activeTimer != nil else { return }
        activeTimer?.togglePause(now: now)
        lastTimerText = activeTimer?.formattedRemaining(now: now) ?? ""
        render(animate: false)
    }
    @objc private func cancelTimer() {
        stopTimerAlarm()
        guard activeTimer != nil else { return }
        activeTimer = nil
        lastTimerText = ""
        expanded = false
        render(animate: true)
    }
    @objc private func clearActivities() { stopTimerAlarm(); store.clear(); updateDisplay() }
    @objc private func toggle() {
        if alarmSound != nil {
            stopTimerAlarm()
            store.remove("timer-done")
            updateDisplay()
            return
        }
        expanded.toggle()
        render(animate: true)
    }
    @objc private func toggleVisibility() { hiddenByUser.toggle(); render(animate: false) }
    @objc private func toggleTopMenuBarMode() { topMenuBarMode.toggle(); render(animate: true) }
    @objc private func toggleRightCollapse() { rightCollapser?.toggle() }
    @objc private func requestAccessibilityPermission() {
        if leftMenuMonitor.hasPermission {
            submit(Activity(id: "ax-ok", kind: .system, title: "左側選單避讓已啟用", detail: "已取得輔助使用權限", ttl: 4))
        } else {
            leftMenuMonitor.requestPermissionPrompt()
            submit(Activity(id: "ax-req", kind: .system, title: "請授與輔助使用權限", detail: "授與後可自動偵測左側選單並避讓", ttl: 6))
        }
    }
    @objc private func frontAppChanged(_ note: Notification) {
        guard sessionActive, topMenuBarMode else { return }
        if let screen = NSScreen.main {
            lastLeftMenuMaxX = leftMenuMonitor.frontmostMenuMaxX(in: screen.frame)
        }
        render(animate: true)
    }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func screenChanged(_ note: Notification) { render(animate: false) }
    @objc private func suspend(_ note: Notification) { if note.name == NSWorkspace.willSleepNotification { sleeping = true } else { foregroundSession = false }; sessionActive = false; store.clear(); displayed = []; panel.orderOut(nil) }
    @objc private func resume(_ note: Notification) { if note.name == NSWorkspace.didWakeNotification { sleeping = false } else { foregroundSession = true }; sessionActive = !sleeping && foregroundSession; battery = BatteryState.read(); render(animate: false) }
    private func displayID(_ screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
    @objc private func moveToMainDisplay() {
        lastDisplayID = nil
        render(animate: false)
    }
    private func render(animate: Bool) {
        guard sessionActive, !hiddenByUser else { panel.orderOut(nil); return }
        let screens = NSScreen.screens
        let displays = screens.compactMap { screen in
            displayID(screen).map {
                IslandDisplay(id: $0, visibleFrame: screen.visibleFrame, screenFrame: screen.frame,
                              notch: IslandPlacement.notch(screen: screen.frame, safeTop: screen.safeAreaInsets.top,
                                                           left: screen.auxiliaryTopLeftArea, right: screen.auxiliaryTopRightArea))
            }
        }
        guard let display = IslandPlacement.select(displays, preferred: lastDisplayID,
                                                    main: CGMainDisplayID())
        else { panel.orderOut(nil); return }

        let hasLiveContent = !displayed.isEmpty || activeTimer != nil || nowPlaying != nil
        let capsuleMode: TopCapsuleMode = !displayed.isEmpty ? .activity : (activeTimer != nil ? .timer : (nowPlaying != nil ? .music : .idle))
        let targetFrame: CGRect
        if display.notch == nil && topMenuBarMode {
            let leftMax = leftMenuMonitor.frontmostMenuMaxX(in: display.screenFrame)
            lastLeftMenuMaxX = leftMax
            guard let layout = IslandPlacement.topCenteredLayout(
                in: display,
                expanded: expanded,
                mode: capsuleMode,
                secondaryCount: max(0, displayed.count - 1),
                leftMenuMaxX: leftMax
            ) else { panel.orderOut(nil); return }
            if layout.hiddenForLeftMenu {
                panel.orderOut(nil)
                return
            }
            targetFrame = layout.frame
        } else {
            guard let frame = IslandPlacement.frame(
                in: display,
                expanded: expanded,
                hasActivity: hasLiveContent,
                secondaryCount: max(0, displayed.count - 1)
            ) else { panel.orderOut(nil); return }
            targetFrame = frame
        }
        let frame = targetFrame
        lastDisplayID = display.id
        let currentTimerText = activeTimer?.formattedRemaining(now: now) ?? ""
        lastTimerText = currentTimerText
        host.rootView = IslandView(
            activities: displayed,
            nowPlaying: nowPlaying,
            timerState: activeTimer,
            timerText: currentTimerText,
            privacy: privacy,
            expanded: expanded,
            insideNotch: display.notch != nil && !hasLiveContent && !expanded,
            notchWidth: display.notch?.width,
            toggle: { [weak self] in self?.toggle() },
            onPrevious: { [weak self] in self?.nowPlayingMonitor?.previousTrack() },
            onPlayPause: { [weak self] in self?.nowPlayingMonitor?.togglePlayPause() },
            onNext: { [weak self] in self?.nowPlayingMonitor?.nextTrack() },
            onTimerTogglePause: { [weak self] in self?.toggleTimerPause() },
            onTimerCancel: { [weak self] in self?.cancelTimer() }
        )
        // 固定在自建 Space 的視窗不會執行 setFrame(animate:)，須用 animator；不需動畫時以零秒取代進行中的動畫。
        let animated = animate && panel.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? 0.18 : 0
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(frame, display: true)
        }
        // 視窗重新顯示後可能回到一般 Space，因此每次顯示都重新固定。
        if !panel.isVisible { panel.orderFrontRegardless(); fixedSpace?.pin(panel) }
    }
    func applicationWillTerminate(_ notification: Notification) {
        stopTimerAlarm()
        timer?.invalidate(); DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self); NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
}
let app = NSApplication.shared
let controller = Controller()
app.delegate = controller
app.run()
#else
// Linux 僅供核心邏輯編譯與測試，無法執行 macOS UI。
print("LegacyIsland UI requires macOS 12 or later.")
#endif
