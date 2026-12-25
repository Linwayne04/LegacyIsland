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
}

struct IslandView: View {
    let activities: [Activity]
    private var activity: Activity? { activities.first }
    private var secondaryCount: Int { max(0, activities.count - 1) }
    let expanded: Bool
    let toggle: () -> Void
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
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let item = activity {
                HStack(spacing: 9) {
                    Image(systemName: symbol(for: item.kind)).font(.system(size: 17, weight: .medium)).foregroundColor(.white.opacity(0.9))
                    Text(item.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    if secondaryCount > 0 { Text("+\(secondaryCount)").font(.system(size: 10, weight: .medium)).foregroundColor(.white.opacity(0.7)) }
                    if let p = item.progress { Text("\(Int(p * 100))%").font(.system(size: 11, design: .monospaced)).foregroundColor(.white.opacity(0.75)) }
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
            } else {
                HStack(spacing: 5) {
                    Spacer(minLength: 0)
                    Circle().fill(Color.white.opacity(0.24)).frame(width: 7, height: 7)
                    if expanded { Text("LegacyIsland").font(.system(size: 12, weight: .medium)) }
                    Spacer(minLength: 0)
                }
                if expanded { Text("目前沒有活動").font(.system(size: 11)).foregroundColor(.white.opacity(0.7)) }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .foregroundColor(.white)
        .background(RoundedRectangle(cornerRadius: expanded ? 22 : 18).fill(Color(red: 0.035, green: 0.035, blue: 0.045)))
        .contentShape(RoundedRectangle(cornerRadius: expanded ? 22 : 18))
        .onTapGesture(perform: toggle)
        .accessibilityLabel(activity?.title ?? "LegacyIsland")
        .accessibilityAddTraits(.isButton)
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
    private var expanded = false
    private var panel: IslandPanel!
    private var host: NSHostingView<IslandView>!
    private var status: NSStatusItem!
    private var timer: Timer?
    private var battery: BatteryState?
    private var lastBatteryPoll: TimeInterval = 0
    private var sessionActive = true
    private var sleeping = false
    private var foregroundSession = true
    private var hiddenByUser = false
    // 僅在系統主要顯示器暫時無法匹配時使用上一個有效 ID。
    private var lastDisplayID: UInt32?
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        panel = IslandPanel(contentRect: NSRect(x: 0, y: 0, width: 110, height: 32), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.level = .statusBar; panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        host = NSHostingView(rootView: IslandView(activities: [], expanded: false, toggle: { [weak self] in self?.toggle() }))
        panel.contentView = host
        setupMenu()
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
        battery = BatteryState.read(); lastBatteryPoll = now
        render(animate: false)
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        timer?.tolerance = 0.15
    }
    private func setupMenu() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "capsule", accessibilityDescription: "LegacyIsland")
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) { let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item) }
        add("顯示／隱藏靈動島", #selector(toggleVisibility))
        add("展開／收合", #selector(toggle))
        add("重新定位至主要顯示器", #selector(moveToMainDisplay))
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
        if now - lastBatteryPoll >= 15 {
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
    @objc private func clearActivities() { store.clear(); updateDisplay() }
    @objc private func toggle() { expanded.toggle(); render(animate: true) }
    @objc private func toggleVisibility() { hiddenByUser.toggle(); render(animate: false) }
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
            displayID(screen).map { IslandDisplay(id: $0, visibleFrame: screen.visibleFrame) }
        }
        guard let display = IslandPlacement.select(displays, preferred: lastDisplayID,
                                                    main: CGMainDisplayID()),
              let frame = IslandPlacement.frame(in: display, expanded: expanded, hasActivity: !displayed.isEmpty, secondaryCount: max(0, displayed.count - 1))
        else { panel.orderOut(nil); return }
        lastDisplayID = display.id
        host.rootView = IslandView(activities: displayed, expanded: expanded, toggle: { [weak self] in self?.toggle() })
        panel.setFrame(frame, display: true, animate: animate && panel.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
    func applicationWillTerminate(_ notification: Notification) {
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
