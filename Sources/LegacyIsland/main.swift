#if os(macOS)
import AppKit
import CoreGraphics
import SwiftUI
import IOKit.ps
import IslandCore

// 預設不搶前景應用程式鍵盤焦點；僅在展開快速便條（Scratchpad）輸入文字時允許成為 Key Window。
final class IslandPanel: NSPanel {
    var allowsKeyFocus: Bool = false
    override var canBecomeKey: Bool { allowsKeyFocus }
    override var canBecomeMain: Bool { false }
    // 位置由 IslandPlacement 決定；不讓 AppKit 把面板推離瀏海區。
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

// 管理兩個 SkyLight 獨立 Space（不需關閉 SIP）：
//   1. desktopSpace（level = 0）：一般桌面與全螢幕 App，避免全螢幕切換時膠囊跟著 Space 滑走。
//   2. lockSpace（level = 401）：鎖定畫面專用 Space，高於 loginwindow（300）與鎖定通知中心（400）；
//      在 macOS 12 Monterey 須搭配 CGSSetWindowLevel + CGSOrderWindow(cid, wid, 1, 0) 強制合成上架。
final class FixedSpace {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, Int32) -> UInt64
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias Show = @convention(c) (Int32, CFArray) -> Int32
    private typealias Hide = @convention(c) (Int32, CFArray) -> Int32
    private typealias Destroy = @convention(c) (Int32, UInt64) -> Int32
    private typealias AddWindows = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32
    private typealias AddWindowsSpaces = @convention(c) (Int32, CFArray, CFArray) -> Void
    private typealias RemoveWindowsSpaces = @convention(c) (Int32, CFArray, CFArray) -> Void
    private typealias OrderWindow = @convention(c) (Int32, Int32, Int32, Int32) -> Int32
    private typealias SetWindowLevel = @convention(c) (Int32, Int32, Int32) -> Int32

    private let connection: Int32
    private var desktopSpace: UInt64
    private var lockSpace: UInt64
    private let createSpace: Create
    private let setSpaceLevel: SetLevel
    private let showSpaces: Show
    private let hideSpaces: Hide?
    private let destroySpace: Destroy?
    private let addWindows: AddWindows
    private let addWindowsSpaces: AddWindowsSpaces?
    private let removeWindowsSpaces: RemoveWindowsSpaces?
    private let orderWindow: OrderWindow?
    private let setWindowLevel: SetWindowLevel?

    init?() {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let main = dlsym(handle, "SLSMainConnectionID"), let create = dlsym(handle, "SLSSpaceCreate"),
              let level = dlsym(handle, "SLSSpaceSetAbsoluteLevel"), let show = dlsym(handle, "SLSShowSpaces"),
              let add = dlsym(handle, "SLSSpaceAddWindowsAndRemoveFromSpaces") else { return nil }
        connection = unsafeBitCast(main, to: Connection.self)()
        createSpace = unsafeBitCast(create, to: Create.self)
        setSpaceLevel = unsafeBitCast(level, to: SetLevel.self)
        showSpaces = unsafeBitCast(show, to: Show.self)
        hideSpaces = dlsym(handle, "SLSHideSpaces").map { unsafeBitCast($0, to: Hide.self) }
        destroySpace = dlsym(handle, "SLSSpaceDestroy").map { unsafeBitCast($0, to: Destroy.self) }
        addWindows = unsafeBitCast(add, to: AddWindows.self)
        addWindowsSpaces = dlsym(handle, "CGSAddWindowsToSpaces").map { unsafeBitCast($0, to: AddWindowsSpaces.self) }
        removeWindowsSpaces = dlsym(handle, "CGSRemoveWindowsFromSpaces").map { unsafeBitCast($0, to: RemoveWindowsSpaces.self) }
        orderWindow = dlsym(handle, "CGSOrderWindow").map { unsafeBitCast($0, to: OrderWindow.self) }
        setWindowLevel = dlsym(handle, "CGSSetWindowLevel").map { unsafeBitCast($0, to: SetWindowLevel.self) }

        desktopSpace = createSpace(connection, 1, 0)
        guard desktopSpace != 0 else { return nil }
        _ = setSpaceLevel(connection, desktopSpace, 0)
        _ = showSpaces(connection, [NSNumber(value: desktopSpace)] as CFArray)

        // 預先建立鎖定畫面專用 Space（level = 401，高於 loginwindow 300 與鎖定通知中心 400）。
        let createdLock = createSpace(connection, 1, 0)
        if createdLock != 0 {
            _ = setSpaceLevel(connection, createdLock, 401)
            _ = showSpaces(connection, [NSNumber(value: createdLock)] as CFArray)
            lockSpace = createdLock
        } else {
            lockSpace = 0
        }
    }

    deinit {
        teardown()
    }

    func pin(_ window: NSWindow) {
        pinToDesktop(window)
    }

    func pinToDesktop(_ window: NSWindow) {
        guard window.windowNumber > 0 else { return }
        let desktopLevel = Int32(CGWindowLevelForKey(.statusWindow)) + 1
        window.level = NSWindow.Level(rawValue: Int(desktopLevel))
        let wid = Int32(window.windowNumber)
        let wArr = [NSNumber(value: window.windowNumber)] as CFArray
        window.orderFrontRegardless()
        if lockSpace != 0 {
            removeWindowsSpaces?(connection, wArr, [NSNumber(value: lockSpace)] as CFArray)
        }
        if desktopSpace != 0 {
            _ = addWindows(connection, desktopSpace, wArr, 7)
            addWindowsSpaces?(connection, wArr, [NSNumber(value: desktopSpace)] as CFArray)
        }
        _ = setWindowLevel?(connection, wid, desktopLevel)
        _ = orderWindow?(connection, wid, 1, 0)
    }

    func pinToLockScreen(_ window: NSWindow) {
        guard window.windowNumber > 0 else { return }
        if lockSpace == 0 {
            let created = createSpace(connection, 1, 0)
            if created != 0 {
                _ = setSpaceLevel(connection, created, 401)
                _ = showSpaces(connection, [NSNumber(value: created)] as CFArray)
                lockSpace = created
            }
        }
        let shieldLevel = CGShieldingWindowLevel() + 2
        window.level = NSWindow.Level(rawValue: Int(shieldLevel))
        let wid = Int32(window.windowNumber)
        let wArr = [NSNumber(value: window.windowNumber)] as CFArray
        window.orderFrontRegardless()
        if desktopSpace != 0 {
            removeWindowsSpaces?(connection, wArr, [NSNumber(value: desktopSpace)] as CFArray)
        }
        if lockSpace != 0 {
            _ = addWindows(connection, lockSpace, wArr, 7)
            addWindowsSpaces?(connection, wArr, [NSNumber(value: lockSpace)] as CFArray)
        }
        _ = setWindowLevel?(connection, wid, shieldLevel)
        _ = orderWindow?(connection, wid, 1, 0)
    }

    func isWindowOnscreen(_ window: NSWindow) -> Bool {
        guard window.windowNumber > 0 else { return false }
        guard let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(window.windowNumber)) as? [[String: Any]],
              let first = info.first else { return false }
        if let n = first[kCGWindowIsOnscreen as String] as? NSNumber {
            return n.boolValue
        }
        return false
    }

    func orderOut(_ window: NSWindow) {
        if window.windowNumber > 0 {
            _ = orderWindow?(connection, Int32(window.windowNumber), 0, 0)
        }
        window.orderOut(nil)
    }

    func teardown() {
        for sid in [lockSpace, desktopSpace] where sid != 0 {
            _ = hideSpaces?(connection, [NSNumber(value: sid)] as CFArray)
            _ = destroySpace?(connection, sid)
        }
        lockSpace = 0
        desktopSpace = 0
    }
}

// 電池資料只從 IOKit 讀取（含剩餘使用／充滿時間估算）。桌機或未驅動電池時安全返回 nil。
struct BatteryState: Equatable {
    let percent: Int
    let ac: Bool
    let timeMinutes: Int?
    var formattedTime: String? {
        BatteryTimeFormatter.format(minutes: timeMinutes, ac: ac)
    }
    static func read() -> BatteryState? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let data = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let capacity = data[kIOPSCurrentCapacityKey] as? Int,
                  let max = data[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            let ac = (data[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            let rawTime: Int? = ac
                ? (data[kIOPSTimeToFullChargeKey] as? Int)
                : (data[kIOPSTimeToEmptyKey] as? Int)
            let validTime = rawTime.flatMap { ($0 > 0 && $0 < 24 * 60) ? $0 : nil }
            return BatteryState(
                percent: min(100, Swift.max(0, Int(Double(capacity) / Double(max) * 100))),
                ac: ac,
                timeMinutes: validTime
            )
        }
        return nil
    }
}

final class Controller: NSObject, NSApplicationDelegate {
    private let settings = IslandSettings()
    private let launchManager = LaunchAtLoginManager()
    private let recognizeMe = RecognizeMeController()
    private var preferencesController: PreferencesWindowController?
    private var store = ActivityStore()
    private var shelf = FileShelfStore()
    private var batteryTracker = BatteryAlertTracker()
    private var displayed: [Activity] = []
    private var activeFaceEvent: FaceEvent?
    private var activeFaceExpiry: TimeInterval = 0
    private var autoExpandedForFace = false
    private var hiddenForFaceEnrollment = false
    private var nowPlaying: NowPlayingState?
    private var activeTimer: IslandTimer?
    private var lastTimerText = ""
    private var alarmSound: NSSound?
    private var previewSound: NSSound?
    private var lastMediaPoll: TimeInterval = 0
    private var lastDownloadPoll: TimeInterval = 0
    private var lastSlowSystemPoll: TimeInterval = 0
    private var privacy: PrivacyState = .inactive
    private var isScreenRecording = false
    private var lastAudio: AudioOutputSnapshot?
    private var lastBrightness: Float?
    private var lastWiFi: WiFiSnapshot?
    private var lastFocus: FocusAssertionState = .inactive
    private var expanded = false
    private var showShelf = false
    private var showClipboard = false
    private var showAudioOutputs = false
    private var showScratchpad = false
    private var audioOutputDevices: [AudioOutputDeviceItem] = []
    private var micMuteState: InputMicMuteState?
    private let calendarMonitor = CalendarEventMonitor()
    private var upcomingMeeting: UpcomingMeeting?
    private var lastCalendarPoll: TimeInterval = 0
    private let scratchpadPersistence = ScratchpadPersistence()
    private var scratchpadStore = ScratchpadStore()
    private var isDragHovered = false
    private let viewModel = IslandViewModel()
    private var panel: IslandPanel!
    private var dropContainer: DropTargetContainerView!
    private var host: NSHostingView<IslandView>!
    private var status: NSStatusItem!
    private var rightCollapser: RightMenuBarCollapser!
    private let leftMenuMonitor = LeftMenuMonitor()
    private let privacyMonitor = PrivacyMonitor()
    private let audioMonitor = SystemAudioMonitor()
    private let brightnessMonitor = DisplayBrightnessMonitor()
    private let wifiMonitor = WiFiMonitor()
    private let focusMonitor = FocusMonitor()
    private let screenRecordingMonitor = ScreenRecordingMonitor()
    private let downloadsMonitor = DownloadsFolderMonitor()
    private let screenshotMonitor = ScreenshotFolderMonitor()
    private let connectivityMonitor = ConnectivityStatusMonitor()
    private let keepAwake = KeepAwakeController()
    private let perfReader = SystemPerfReader()
    private let networkReader = NetworkThroughputReader()
    private let inputCapsMonitor = InputSourceAndCapsMonitor()
    private let clipboardMonitor = ClipboardMonitor()
    private var latestPerf = SystemPerfSnapshot(cpuPercent: 0, memoryPercent: 0)
    private var latestNetSpeed: NetworkSpeedSnapshot = .zero
    private var latestDisk: DiskStorageSnapshot?
    private var didWarnLowDisk = false
    private var lastDiskPoll: TimeInterval = 0
    private var lastPerfPoll: TimeInterval = 0
    private var hotkeyManager: GlobalHotkeyManager?
    private var nowPlayingMonitor: NowPlayingMonitor!
    private var lastConnectivity: ConnectivityState?
    private var activeDownload: DownloadIslandModel?
    private var activeDownloadExpiry: TimeInterval = 0
    private var activeScreenshot: ScreenshotFileEntry?
    private var activeScreenshotExpiry: TimeInterval = 0
    private var pendingRevealURL: URL?
    private var outsideClickMonitor: Any?
    private var hoverWorkItem: DispatchWorkItem?
    private var expandedByHover = false
    private let fixedSpace = FixedSpace()
    private let lockScreenMonitor = LockScreenMonitor()
    private var surfaceMode: IslandDisplaySurfaceMode = .desktop
    private var appliedSurfaceMode: IslandDisplaySurfaceMode? = nil
    private var timer: Timer?
    private var battery: BatteryState?
    private var lastBatteryPoll: TimeInterval = 0
    private var sessionActive: Bool { surfaceMode == .desktop }
    private var hiddenByUser = false
    private var lastLeftMenuMaxX: CGFloat?
    private var lastDisplayID: UInt32?
    private var lastCanvasFrame: CGRect = .zero
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    // 固定透明畫布尺寸：容納展開卡片＋彈簧過衝與柔光陰影，避免 resize NSWindow 造成卡頓或圓角裁切。
    private static let canvasSize = CGSize(width: 420, height: 240)

    // 狀態選單動態勾選項目參照。
    private var topModeMenuItem: NSMenuItem?
    private var autoRecollapseMenuItem: NSMenuItem?
    private var toneMenuItems: [AlarmTone: NSMenuItem] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        panel = IslandPanel(contentRect: NSRect(origin: .zero, size: Self.canvasSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        // 高於系統選單列（statusWindow = 25）一層，讓膠囊可穩固嵌在最頂端中央。
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        viewModel.onToggle = { [weak self] in self?.toggle() }
        viewModel.onPrevious = { [weak self] in self?.nowPlayingMonitor?.previousTrack() }
        viewModel.onPlayPause = { [weak self] in self?.nowPlayingMonitor?.togglePlayPause() }
        viewModel.onNext = { [weak self] in self?.nowPlayingMonitor?.nextTrack() }
        viewModel.onSeek = { [weak self] fraction in self?.nowPlayingMonitor?.seek(to: fraction) }
        viewModel.onTimerTogglePause = { [weak self] in self?.toggleTimerPause() }
        viewModel.onTimerExtendMinute = { [weak self] in self?.extendTimerOneMinute() }
        viewModel.onTimerCancel = { [weak self] in self?.cancelTimer() }
        viewModel.onRemoveShelfItem = { [weak self] id in self?.removeShelfItem(id: id) }
        viewModel.onClearShelf = { [weak self] in self?.clearShelf() }
        viewModel.onAirDropShelf = { [weak self] in self?.airDropShelfItems() }
        viewModel.onRevealDownload = { [weak self] in self?.revealActiveDownload() }
        viewModel.onOpenDownload = { [weak self] in self?.openActiveDownload() }
        viewModel.onDismissDownload = { [weak self] in self?.dismissActiveDownload() }
        viewModel.onCopyClipboardEntry = { [weak self] entry in self?.copyClipboardEntry(entry) }
        viewModel.onOpenClipboardURL = { [weak self] entry in self?.openClipboardURL(entry) }
        viewModel.onToggleClipboardPin = { [weak self] id in self?.toggleClipboardPin(id) }
        viewModel.onRemoveClipboardEntry = { [weak self] id in self?.removeClipboardEntry(id) }
        viewModel.onClearClipboard = { [weak self] in self?.clearClipboardHistory() }
        viewModel.onQuickStartPomodoro = { [weak self] in self?.startTimer(label: "番茄鐘", minutes: 25) }
        viewModel.onStartPomodoroBreak = { [weak self] in self?.startPomodoroBreak() }
        viewModel.onQuickStartTimer = { [weak self] mins in
            let title = (mins == 25) ? "番茄鐘" : "計時器"
            self?.startTimer(label: title, minutes: mins)
        }
        viewModel.onQuickToggleShelf = { [weak self] in self?.toggleShelf() }
        viewModel.onQuickToggleClipboard = { [weak self] in self?.toggleClipboard() }
        viewModel.onQuickToggleKeepAwake = { [weak self] in self?.toggleKeepAwake() }
        viewModel.onToggleAudioOutputs = { [weak self] in self?.toggleAudioOutputs() }
        viewModel.onSelectAudioOutput = { [weak self] id in self?.selectAudioOutput(id) }
        viewModel.onSetOutputVolume = { [weak self] v in self?.setSystemOutputVolume(v) }
        viewModel.onToggleOutputMute = { [weak self] in self?.toggleSystemOutputMute() }
        viewModel.onToggleMicMute = { [weak self] in self?.toggleMicMute() }
        viewModel.onToggleScratchpad = { [weak self] in self?.toggleScratchpad() }
        viewModel.onOpenStorageFinder = { [weak self] in self?.openTrashOrStorage() }
        viewModel.onScratchpadChanged = { [weak self] text in self?.updateScratchpad(text) }
        viewModel.onCopyScratchpad = { [weak self] in self?.copyScratchpad() }
        viewModel.onCopyCalcResult = { [weak self] result in self?.copyCalcResult(result) }
        viewModel.onClearScratchpad = { [weak self] in self?.clearScratchpad() }
        viewModel.onJoinMeeting = { [weak self] in self?.joinUpcomingMeeting() }
        viewModel.onOpenCalendarApp = { [weak self] in self?.openCalendarApp() }
        viewModel.onDismissMeeting = { [weak self] in self?.dismissUpcomingMeeting() }
        viewModel.onCopyScreenshot = { [weak self] in self?.copyScreenshotImage() }
        viewModel.onAirDropScreenshot = { [weak self] in self?.airDropScreenshot() }
        viewModel.onAddScreenshotToShelf = { [weak self] in self?.addScreenshotToShelf() }
        viewModel.onTrashScreenshot = { [weak self] in self?.trashScreenshot() }
        viewModel.onDismissScreenshot = { [weak self] in self?.dismissScreenshot() }
        scratchpadStore = ScratchpadStore(text: scratchpadPersistence.load())
        viewModel.scratchpadText = scratchpadStore.text
        calendarMonitor.onStoreChanged = { [weak self] in
            self?.refreshCalendar(force: true)
        }
        inputCapsMonitor.onInputSourceChanged = { [weak self] badge in
            guard let self = self, self.sessionActive, self.settings.showInputSourceHUD else { return }
            self.submit(Activity(id: "input-source", kind: .system, title: badge.shortLabel, detail: "輸入法 · \(badge.fullName)", ttl: 1.5))
        }
        inputCapsMonitor.onCapsLockChanged = { [weak self] enabled in
            guard let self = self, self.sessionActive, self.settings.showCapsLockHUD else { return }
            self.submit(Activity(id: "caps-lock", kind: .system, title: enabled ? "大寫鎖定已開啟" : "大寫鎖定已關閉", detail: "Caps Lock", ttl: 1.4))
        }
        latestDisk = DiskSpaceReader.readRoot()

        host = NSHostingView(rootView: IslandView(model: viewModel))
        dropContainer = DropTargetContainerView(frame: NSRect(origin: .zero, size: Self.canvasSize))
        dropContainer.onDragHoverChanged = { [weak self] hovering in
            guard let self = self, self.isDragHovered != hovering else { return }
            self.isDragHovered = hovering
            if hovering {
                self.expanded = true
                self.showShelf = true
            } else if self.shelf.isEmpty {
                self.showShelf = false
                self.expanded = false
            }
            self.render(animate: true)
        }
        dropContainer.onFilesDropped = { [weak self] urls in
            guard let self = self else { return }
            let paths = urls.map(\.path)
            if self.shelf.add(paths: paths, now: self.now) > 0 {
                self.expanded = true
                self.showShelf = true
                self.render(animate: true)
            }
        }
        dropContainer.onPointerHoverChanged = { [weak self] hovering in
            self?.handlePointerHover(hovering)
        }
        host.frame = dropContainer.bounds
        host.autoresizingMask = [.width, .height]
        dropContainer.addSubview(host)
        panel.contentView = dropContainer

        setupMenu()
        rightCollapser = RightMenuBarCollapser(
            autoRecollapseEnabled: settings.autoRecollapseRightBar,
            autoRecollapseDelay: settings.autoRecollapseDelay
        )
        settings.onChange = { [weak self] in
            guard let self = self else { return }
            self.rightCollapser?.autoRecollapseEnabled = self.settings.autoRecollapseRightBar
            self.rightCollapser?.autoRecollapseDelay = self.settings.autoRecollapseDelay
            if !self.settings.autoRecollapseRightBar { self.rightCollapser?.cancelAutoRecollapse() }
            self.hotkeyManager?.setEnabled(self.settings.enableGlobalHotkeys)
            self.syncOutsideClickMonitor()
            self.syncMenuCheckmarks()
            self.applySessionState(self.lockScreenMonitor.state)
            self.render(animate: true)
        }
        hotkeyManager = GlobalHotkeyManager { [weak self] shortcut in
            guard let self = self, self.sessionActive else { return }
            switch shortcut {
            case .toggleIsland:
                self.toggle()
            case .toggleShelf:
                self.toggleShelf()
            case .toggleTimer:
                if self.activeTimer != nil {
                    self.toggleTimerPause()
                } else {
                    self.startTimer(label: "番茄鐘", minutes: 25)
                }
            case .toggleClipboard:
                self.toggleClipboard()
            case .toggleKeepAwake:
                self.toggleKeepAwake()
            case .toggleAudioOutputs:
                self.toggleAudioOutputs()
            case .toggleMicMute:
                self.toggleMicMute()
            case .toggleScratchpad:
                self.toggleScratchpad()
            }
        }
        hotkeyManager?.setEnabled(settings.enableGlobalHotkeys)
        nowPlayingMonitor = NowPlayingMonitor { [weak self] state in
            guard let self = self else { return }
            self.nowPlaying = state
            self.render(animate: true)
        }
        privacy = privacyMonitor.read()
        lastAudio = audioMonitor.read()
        lastBrightness = brightnessMonitor.read()
        lastWiFi = wifiMonitor.read()
        lastFocus = focusMonitor.read()
        lastConnectivity = connectivityMonitor.read()
        isScreenRecording = settings.showScreenRecordingIndicator ? screenRecordingMonitor.isRecording() : false
        lastSlowSystemPoll = now

        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(receive(_:)), name: Activity.notification, object: nil, suspensionBehavior: .drop)
        dnc.addObserver(self, selector: #selector(receiveFace(_:)), name: FaceEvent.notification, object: nil, suspensionBehavior: .drop)
        dnc.addObserver(self, selector: #selector(receiveResearch(_:)), name: ResearchEvent.notification, object: nil, suspensionBehavior: .drop)
        dnc.addObserver(self, selector: #selector(receiveControl(_:)), name: IslandControlCommand.notification, object: nil, suspensionBehavior: .drop)
        dnc.addObserver(self, selector: #selector(screenUnlocked(_:)), name: Notification.Name("com.apple.screenIsUnlocked"), object: nil, suspensionBehavior: .drop)
        dnc.addObserver(self, selector: #selector(focusDistributedChanged(_:)), name: Notification.Name("_NSDoNotDisturbEnabledNotification"), object: nil, suspensionBehavior: .drop)
        dnc.addObserver(self, selector: #selector(focusDistributedChanged(_:)), name: Notification.Name("_NSDoNotDisturbDisabledNotification"), object: nil, suspensionBehavior: .drop)
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged(_:)), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(frontAppChanged(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(volumeMounted(_:)), name: NSWorkspace.didMountNotification, object: nil)
        workspace.addObserver(self, selector: #selector(volumeUnmounted(_:)), name: NSWorkspace.didUnmountNotification, object: nil)

        lockScreenMonitor.onChange = { [weak self] state in
            self?.applySessionState(state)
        }
        lockScreenMonitor.start()
        surfaceMode = LockScreenDisplayPolicy.resolve(state: lockScreenMonitor.state, showOnLockScreen: settings.showOnLockScreen)
        if let b = BatteryState.read() {
            battery = b
            _ = batteryTracker.update(percent: b.percent, ac: b.ac)
        }
        lastBatteryPoll = now
        render(animate: false)
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        timer?.tolerance = 0.15
    }

    private func syncViewModel(insideNotch: Bool, notchWidth: CGFloat?, pillSize: CGSize, topPadding: CGFloat, useFixedCanvas: Bool, visible: Bool, animate: Bool) {
        let apply = {
            self.viewModel.activities = self.displayed
            self.viewModel.nowPlaying = self.nowPlaying
            self.viewModel.timerState = self.activeTimer
            self.viewModel.timerText = self.activeTimer?.formattedRemaining(now: self.now) ?? ""
            self.viewModel.isAlarmRinging = (self.alarmSound != nil)
            self.viewModel.shelfItems = self.shelf.items
            self.viewModel.showShelf = self.showShelf
            self.viewModel.isDragHovered = self.isDragHovered
            self.viewModel.privacy = self.privacy
            self.viewModel.isScreenRecording = self.isScreenRecording
            self.viewModel.faceEvent = self.activeFaceEvent
            self.viewModel.downloadState = self.activeDownload
            self.viewModel.clipboardEntries = self.clipboardMonitor.store.entries
            self.viewModel.showClipboard = self.showClipboard
            self.viewModel.audioOutputs = self.audioOutputDevices
            self.viewModel.outputVolume = Double(self.lastAudio?.volume ?? 0.5)
            self.viewModel.outputMuted = self.lastAudio?.isMuted ?? false
            self.viewModel.showAudioOutputs = self.showAudioOutputs
            self.viewModel.micMuteState = self.micMuteState
            self.viewModel.showScratchpad = self.showScratchpad
            self.viewModel.scratchpadText = self.scratchpadStore.text
            self.viewModel.upcomingMeeting = self.upcomingMeeting
            let wallNow = Date().timeIntervalSince1970
            self.viewModel.meetingCompactStatus = self.upcomingMeeting?.compactStatus(now: wallNow) ?? ""
            self.viewModel.meetingDetailText = self.upcomingMeeting?.detailText(now: wallNow) ?? ""
            self.viewModel.activeScreenshot = self.activeScreenshot
            self.viewModel.keepAwakeActive = self.keepAwake.isActive
            self.viewModel.keepAwakeRemaining = self.keepAwake.remainingMinutesText(now: self.now)
            self.viewModel.showIdleDashboard = self.settings.showIdleDashboard
            self.viewModel.batteryPercent = self.battery?.percent
            self.viewModel.batteryAC = self.battery?.ac ?? false
            self.viewModel.batteryTimeText = self.battery?.formattedTime
            self.viewModel.perf = self.latestPerf
            self.viewModel.networkSpeed = self.latestNetSpeed
            self.viewModel.diskStorage = self.latestDisk
            self.viewModel.expanded = self.expanded
            self.viewModel.insideNotch = insideNotch
            self.viewModel.notchWidth = notchWidth
            self.viewModel.pillSize = pillSize
            self.viewModel.topPadding = topPadding
            self.viewModel.useFixedCanvas = useFixedCanvas
            self.viewModel.isVisible = visible
            self.viewModel.isLockScreen = (self.surfaceMode == .lockScreen)
        }
        if animate, let anim = IslandMotion.morph {
            withAnimation(anim, apply)
        } else {
            apply()
        }
    }

    private func setupMenu() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.autosaveName = "LegacyIsland.Main"
        status.button?.image = NSImage(systemSymbolName: "capsule", accessibilityDescription: "LegacyIsland")
        let menu = NSMenu()
        @discardableResult
        func add(_ title: String, _ action: Selector, to targetMenu: NSMenu = menu) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            targetMenu.addItem(item)
            return item
        }
        add("顯示／隱藏靈動島", #selector(toggleVisibility))
        add("展開／收合", #selector(toggle))
        add("開啟／關閉檔案暫存托盤", #selector(toggleShelf))
        add("開啟／關閉剪貼簿歷史", #selector(toggleClipboard))
        add("開啟／關閉快速便條", #selector(toggleScratchpad))
        add("切換音訊輸出裝置", #selector(toggleAudioOutputs))
        add("靜音／取消靜音麥克風", #selector(toggleMicMute))
        add("重新定位至主要顯示器", #selector(moveToMainDisplay))
        menu.addItem(.separator())

        let keepAwakeMenu = NSMenu()
        add("切換防休眠（持續）", #selector(toggleKeepAwake), to: keepAwakeMenu)
        add("防休眠 30 分鐘", #selector(keepAwake30m), to: keepAwakeMenu)
        add("防休眠 1 小時", #selector(keepAwake60m), to: keepAwakeMenu)
        add("關閉防休眠", #selector(disableKeepAwake), to: keepAwakeMenu)
        let keepAwakeRoot = NSMenuItem(title: "防休眠（Keep Awake）", action: nil, keyEquivalent: "")
        keepAwakeRoot.submenu = keepAwakeMenu
        menu.addItem(keepAwakeRoot)

        let timerMenu = NSMenu()
        add("1 分鐘", #selector(startTimer1m), to: timerMenu)
        add("5 分鐘", #selector(startTimer5m), to: timerMenu)
        add("15 分鐘", #selector(startTimer15m), to: timerMenu)
        add("25 分鐘（番茄鐘）", #selector(startTimer25m), to: timerMenu)
        timerMenu.addItem(.separator())
        add("暫停／繼續計時", #selector(toggleTimerPause), to: timerMenu)
        add("取消計時器", #selector(cancelTimer), to: timerMenu)
        let timerRoot = NSMenuItem(title: "倒數計時器", action: nil, keyEquivalent: "")
        timerRoot.submenu = timerMenu
        menu.addItem(timerRoot)

        let faceMenu = NSMenu()
        add("開啟 RecognizeMe 系統偏好設定面板", #selector(openRecognizeMePrefPane), to: faceMenu)
        add("開啟 RecognizeMe 設定／註冊人臉", #selector(openRecognizeMeSetup), to: faceMenu)
        add("新增備用外貌", #selector(openRecognizeMeAlternate), to: faceMenu)
        add("背景啟動 RecognizeMe 服務", #selector(startRecognizeMeAgent), to: faceMenu)
        add("停止 RecognizeMe 服務", #selector(stopRecognizeMeAgent), to: faceMenu)
        faceMenu.addItem(.separator())
        add("預覽靈動島 Face ID 動效", #selector(previewFaceID), to: faceMenu)
        let faceRoot = NSMenuItem(title: "人臉辨識（RecognizeMe）", action: nil, keyEquivalent: "")
        faceRoot.submenu = faceMenu
        menu.addItem(faceRoot)

        let settingsMenu = NSMenu()
        let prefsItem = NSMenuItem(title: "開啟偏好設定視窗…", action: #selector(openPreferences), keyEquivalent: ",")
        prefsItem.target = self
        settingsMenu.addItem(prefsItem)
        settingsMenu.addItem(.separator())
        topModeMenuItem = add("最頂居中模式（選單列內）", #selector(toggleTopMenuBarMode), to: settingsMenu)
        autoRecollapseMenuItem = add("右側圖示 8 秒自動重收合", #selector(toggleAutoRecollapse), to: settingsMenu)
        add("立即收合／展開右側圖示", #selector(toggleRightCollapse), to: settingsMenu)
        add("檢查左側選單避讓權限（輔助使用）", #selector(requestAccessibilityPermission), to: settingsMenu)
        settingsMenu.addItem(.separator())
        let toneMenu = NSMenu()
        for tone in AlarmTone.allCases {
            let item = NSMenuItem(title: tone.title, action: #selector(selectAlarmTone(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = tone.rawValue
            toneMenu.addItem(item)
            toneMenuItems[tone] = item
        }
        let toneRoot = NSMenuItem(title: "計時器鈴聲", action: nil, keyEquivalent: "")
        toneRoot.submenu = toneMenu
        settingsMenu.addItem(toneRoot)
        let settingsRoot = NSMenuItem(title: "偏好設定", action: nil, keyEquivalent: "")
        settingsRoot.submenu = settingsMenu
        menu.addItem(settingsRoot)
        syncMenuCheckmarks()

        menu.addItem(.separator())
        add("讀取電池", #selector(showBattery))
        add("清除活動與暫存托盤", #selector(clearActivities))
        menu.addItem(.separator())
        add("結束 LegacyIsland", #selector(quit))
        status.menu = menu
    }

    private func syncMenuCheckmarks() {
        topModeMenuItem?.state = settings.topMenuBarMode ? .on : .off
        autoRecollapseMenuItem?.state = settings.autoRecollapseRightBar ? .on : .off
        let currentTone = settings.alarmTone
        for (tone, item) in toneMenuItems {
            item.state = (tone == currentTone) ? .on : .off
        }
    }

    private func submit(_ a: Activity) {
        guard sessionActive, store.submit(a, now: now) else { return }
        updateDisplay()
    }
    @objc private func receive(_ note: Notification) {
        guard let payload = note.userInfo?["json"] as? String, payload.utf8.count <= 4096,
              let a = try? JSONDecoder().decode(Activity.self, from: Data(payload.utf8)), a.isValid, a.id.utf8.count <= 119 else { return }
        submit(Activity(id: "external:" + a.id, kind: a.kind, title: "外部 · " + String(a.title.prefix(74)), detail: "外部事件 · " + String(a.detail.prefix(110)), progress: a.progress, ttl: a.ttl))
    }
    @objc private func receiveFace(_ note: Notification) {
        guard surfaceMode != .hidden, let payload = note.userInfo?["json"] as? String,
              payload.utf8.count <= 512,
              let event = try? JSONDecoder().decode(FaceEvent.self, from: Data(payload.utf8)), event.isValid else { return }
        handleFaceEvent(event)
    }
    private func handleFaceEvent(_ event: FaceEvent, isPreview: Bool = false) {
        if event.phase == .stopped {
            activeFaceEvent = nil
            activeFaceExpiry = 0
            hiddenForFaceEnrollment = false
            if autoExpandedForFace {
                expanded = false
                autoExpandedForFace = false
            }
            store.remove("face:external")
            updateDisplay()
            render(animate: true)
            return
        }
        // 真實註冊期間（.enrolling），RecognizeMe 原生 NotchCaptureView 會在螢幕頂部中央展開即時相機畫面與四段光環；
        // LegacyIsland 暫時避讓（隱藏頂部膠囊），避免遮擋或重疊相機預覽。
        if !isPreview && event.phase == .enrolling {
            hiddenForFaceEnrollment = true
            activeFaceEvent = nil
            activeFaceExpiry = now + 150
            render(animate: true)
            return
        }
        hiddenForFaceEnrollment = false
        activeFaceEvent = event
        let ttl: TimeInterval = (event.phase == .candidate || event.phase == .rejected || event.phase == .timeout || event.phase == .error) ? 2.4 : 12.0
        activeFaceExpiry = now + ttl
        // 鎖定畫面維持精簡橫向人臉辨識膠囊，避免遮擋時鐘與密碼欄；一般桌面（如預覽動效）則展開成 iPhone Face ID 卡片。
        if surfaceMode == .desktop && !expanded {
            expanded = true
            autoExpandedForFace = true
        }
        render(animate: true)
    }
    @objc private func receiveResearch(_ note: Notification) {
        guard sessionActive, let payload = note.userInfo?["json"] as? String,
              payload.utf8.count <= 512,
              let event = try? JSONDecoder().decode(ResearchEvent.self, from: Data(payload.utf8)), event.isValid else { return }
        if event.phase == .stopped { store.remove(ResearchEvent.activityID); updateDisplay(); return }
        if let activity = event.activity { submit(activity) }
    }
    @objc private func receiveControl(_ note: Notification) {
        guard sessionActive, let payload = note.userInfo?["json"] as? String,
              payload.utf8.count <= 512,
              let cmd = try? JSONDecoder().decode(IslandControlCommand.self, from: Data(payload.utf8)),
              cmd.isValid else { return }
        switch cmd.action {
        case .toggle:
            toggle()
        case .toggleShelf:
            toggleShelf()
        case .toggleClipboard:
            toggleClipboard()
        case .toggleAudioOutputs:
            toggleAudioOutputs()
        case .toggleMicMute:
            toggleMicMute()
        case .toggleScratchpad:
            toggleScratchpad()
        case .toggleKeepAwake:
            toggleKeepAwake()
        case .timerStart:
            if let duration = cmd.duration {
                startTimer(label: cmd.label?.isEmpty == false ? cmd.label! : "計時器", seconds: duration)
            }
        case .timerTogglePause:
            toggleTimerPause()
        case .timerCancel:
            cancelTimer()
        }
    }
    @objc private func screenUnlocked(_ note: Notification) {
        guard sessionActive, settings.showUnlockAlerts else { return }
        submit(Activity(id: "unlock", kind: .system, title: "已解鎖", detail: "歡迎回來", ttl: 2.5))
    }
    @objc private func focusDistributedChanged(_ note: Notification) {
        guard sessionActive, settings.showFocusAlerts else { return }
        let enabled = (note.name.rawValue == "_NSDoNotDisturbEnabledNotification")
        focusMonitor.applyDistributedHint(active: enabled)
        let nextFocus = focusMonitor.current
        if nextFocus != lastFocus {
            lastFocus = nextFocus
            if nextFocus.isActive {
                submit(Activity(id: "focus", kind: .system, title: nextFocus.displayName, detail: "已開啟專注模式", ttl: 3.5))
            } else {
                submit(Activity(id: "focus", kind: .system, title: "專注模式已關閉", detail: "恢復一般通知", ttl: 2.5))
            }
        }
    }
    private func updateDisplay() {
        let next = store.snapshot(now: now)
        if displayed != next { displayed = next; render(animate: true) }
    }
    private func tick() {
        lockScreenMonitor.recalibrate()
        if surfaceMode == .hidden { return }
        if surfaceMode == .lockScreen {
            if (activeFaceEvent != nil || hiddenForFaceEnrollment) && now >= activeFaceExpiry {
                activeFaceEvent = nil
                activeFaceExpiry = 0
                hiddenForFaceEnrollment = false
                render(animate: true)
            }
            if let t = activeTimer {
                if t.isFinished(now: now) {
                    activeTimer = nil
                    lastTimerText = ""
                    playTimerAlarm()
                    render(animate: true)
                } else {
                    let text = t.formattedRemaining(now: now)
                    if text != lastTimerText {
                        lastTimerText = text
                        render(animate: false)
                    }
                }
            }
            let nextPrivacy = privacyMonitor.read()
            if nextPrivacy != privacy {
                privacy = nextPrivacy
                render(animate: false)
            }
            if now - lastMediaPoll >= 2 {
                lastMediaPoll = now
                if let np = nowPlaying, np.isPlaying {
                    nowPlayingMonitor?.refresh()
                }
            }
            if !hiddenByUser && !hiddenForFaceEnrollment && fixedSpace?.isWindowOnscreen(panel) == false {
                fixedSpace?.pinToLockScreen(panel)
                CATransaction.flush()
            }
            return
        }
        guard sessionActive else { return }
        let primaryID = CGMainDisplayID()
        if !hiddenByUser, lastDisplayID != primaryID,
           NSScreen.screens.contains(where: { displayID($0) == primaryID }) {
            render(animate: false)
        }
        updateDisplay()
        if (activeFaceEvent != nil || hiddenForFaceEnrollment) && now >= activeFaceExpiry {
            activeFaceEvent = nil
            activeFaceExpiry = 0
            hiddenForFaceEnrollment = false
            if autoExpandedForFace {
                expanded = false
                autoExpandedForFace = false
            }
            render(animate: true)
        }
        if activeDownload != nil && activeDownloadExpiry > 0 && now >= activeDownloadExpiry && !expanded {
            activeDownload = nil
            activeDownloadExpiry = 0
            render(animate: true)
        }
        if activeScreenshot != nil && activeScreenshotExpiry > 0 && now >= activeScreenshotExpiry && !expanded {
            activeScreenshot = nil
            activeScreenshotExpiry = 0
            render(animate: true)
        }
        if now - lastMediaPoll >= 2 {
            lastMediaPoll = now
            if let np = nowPlaying, np.isPlaying || np.artworkData == nil {
                nowPlayingMonitor?.refresh()
            }
        }
        if let t = activeTimer {
            if t.isFinished(now: now) {
                let wasPomodoro = t.isPomodoroWork
                activeTimer = nil
                lastTimerText = ""
                expanded = false
                playTimerAlarm()
                if wasPomodoro {
                    submit(Activity(id: "timer-done", kind: .system, title: "番茄鐘完成", detail: "點擊停止響鈴，可開啟 5 分鐘短休", ttl: 12))
                } else {
                    submit(Activity(id: "timer-done", kind: .system, title: "\(t.label)完成", detail: "點擊靈動島停止響鈴", ttl: 12))
                }
                render(animate: true)
            } else {
                let text = t.formattedRemaining(now: now)
                if text != lastTimerText {
                    lastTimerText = text
                    render(animate: false)
                }
            }
        }
        let nextPrivacy = privacyMonitor.read()
        if nextPrivacy != privacy {
            privacy = nextPrivacy
            render(animate: false)
        }
        if settings.showAudioAlerts, let audio = audioMonitor.read() {
            if let prev = lastAudio {
                if audio.deviceID != prev.deviceID && audio.isBluetooth {
                    let btInfo = BluetoothBatteryReader.readBattery(matching: audio.deviceName)
                    submit(Activity(
                        id: "bt-audio",
                        kind: .system,
                        title: audio.deviceName,
                        detail: btInfo.detailText,
                        progress: btInfo.primaryProgress,
                        ttl: 4.5
                    ))
                } else if audio.isMuted != prev.isMuted {
                    submit(Activity(id: "audio-mute", kind: .system, title: audio.isMuted ? "已靜音" : "取消靜音", detail: audio.deviceName, ttl: 2.5))
                } else if let v = audio.volume, let pv = prev.volume, abs(v - pv) >= 0.02 {
                    submit(Activity(id: "audio-vol", kind: .system, title: "音量", detail: audio.deviceName, progress: Double(v), ttl: 2.2))
                }
            }
            lastAudio = audio
        }
        if settings.showBrightnessAlerts, let b = brightnessMonitor.read() {
            if let prev = lastBrightness, abs(b - prev) >= 0.02 {
                submit(Activity(id: "brightness", kind: .system, title: "螢幕亮度", detail: "內建顯示器", progress: Double(b), ttl: 2.2))
            }
            lastBrightness = b
        }
        if settings.enableClipboardHistory, clipboardMonitor.poll(now: now) {
            if showClipboard { render(animate: false) }
        }
        if keepAwake.checkExpiry(now: now) {
            submit(Activity(id: "keep-awake", kind: .system, title: "防休眠已結束", detail: "已恢復系統自動休眠", ttl: 3))
            render(animate: true)
        }
        if expanded && settings.showIdleDashboard && now - lastPerfPoll >= 1.5 {
            lastPerfPoll = now
            latestPerf = perfReader.read()
            latestNetSpeed = networkReader.read(now: now)
            latestDisk = DiskSpaceReader.readRoot()
            viewModel.perf = latestPerf
            viewModel.networkSpeed = latestNetSpeed
            viewModel.diskStorage = latestDisk
            viewModel.keepAwakeRemaining = keepAwake.remainingMinutesText(now: now)
        }
        if now - lastDiskPoll >= 60.0 {
            lastDiskPoll = now
            if let disk = DiskSpaceReader.readRoot() {
                latestDisk = disk
                if settings.showLowDiskAlert && disk.isCriticalSpace && !didWarnLowDisk {
                    didWarnLowDisk = true
                    submit(Activity(id: "disk-low", kind: .system, title: "磁碟空間不足", detail: "剩餘僅 \(disk.formattedFree)，建議清理暫存檔", ttl: 6.0))
                } else if !disk.isLowSpace {
                    didWarnLowDisk = false
                }
            }
        }
        if settings.showScreenshotAlerts, let shot = screenshotMonitor.poll() {
            activeScreenshot = shot
            activeScreenshotExpiry = now + 10.0
            render(animate: true)
        }
        if settings.showDownloadAlerts && now - lastDownloadPoll >= 0.5 {
            lastDownloadPoll = now
            switch downloadsMonitor.poll(now: now) {
            case .active(let dl):
                // 若剛顯示「完成」提示且尚未到期，避免被背景殘留的「已暫停」下載立刻覆蓋掉完成狀態。
                if let cur = activeDownload, cur.isCompleted, now < activeDownloadExpiry, dl.isPaused {
                    break
                }
                let suffix = dl.activeCount > 1 ? " 等 \(dl.activeCount) 項" : ""
                let next = DownloadIslandModel(
                    fileName: dl.displayName + suffix,
                    filePath: dl.path,
                    compactStatus: dl.compactStatus,
                    detailText: dl.detailText,
                    progress: dl.progress,
                    isPaused: dl.isPaused,
                    isCompleted: false
                )
                if activeDownload != next {
                    activeDownload = next
                    activeDownloadExpiry = now + 5.0
                    render(animate: true)
                } else {
                    activeDownloadExpiry = now + 5.0
                }
            case .completed(let name, let path, let bytes):
                let detail = bytes > 0
                    ? "下載完成 · \(ByteRateFormatter.formatBytes(bytes))"
                    : "下載完成"
                activeDownload = DownloadIslandModel(
                    fileName: name,
                    filePath: path,
                    compactStatus: "完成",
                    detailText: detail,
                    progress: 1.0,
                    isPaused: false,
                    isCompleted: true
                )
                // 下載完成後維持收合 12 秒，點一下膠囊即可展開查看完整檔名與按鈕。
                activeDownloadExpiry = now + 12.0
                render(animate: true)
            case .idle:
                if let cur = activeDownload, !cur.isCompleted {
                    activeDownload = nil
                    activeDownloadExpiry = 0
                    render(animate: true)
                }
            }
        }
        if settings.showCalendarAlerts && now - lastCalendarPoll >= 15.0 {
            lastCalendarPoll = now
            refreshCalendar(force: false)
        }
        if now - lastSlowSystemPoll >= 2.0 {
            lastSlowSystemPoll = now
            if settings.showWiFiAlerts, let wifi = wifiMonitor.read() {
                if let prev = lastWiFi, prev != wifi {
                    if !wifi.powerOn {
                        submit(Activity(id: "wifi", kind: .system, title: "Wi-Fi 已關閉", detail: "無線網路停用", ttl: 3))
                    } else if let ssid = wifi.ssid, !ssid.isEmpty {
                        submit(Activity(id: "wifi", kind: .system, title: ssid, detail: "Wi-Fi 已連線", ttl: 3.5))
                    } else if prev.ssid != nil {
                        submit(Activity(id: "wifi", kind: .system, title: "Wi-Fi 已斷線", detail: "尚未連線至網路", ttl: 3))
                    }
                }
                lastWiFi = wifi
            }
            if settings.showFocusAlerts {
                let nextFocus = focusMonitor.read()
                if nextFocus != lastFocus {
                    lastFocus = nextFocus
                    if nextFocus.isActive {
                        submit(Activity(id: "focus", kind: .system, title: nextFocus.displayName, detail: "已開啟專注模式", ttl: 3.5))
                    } else {
                        submit(Activity(id: "focus", kind: .system, title: "專注模式已關閉", detail: "恢復一般通知", ttl: 2.5))
                    }
                }
            }
            let nextRec = settings.showScreenRecordingIndicator ? screenRecordingMonitor.isRecording() : false
            if nextRec != isScreenRecording {
                isScreenRecording = nextRec
                if nextRec {
                    submit(Activity(id: "screen-rec", kind: .system, title: "正在錄製螢幕", detail: "原生螢幕錄製進行中", ttl: 3.5))
                }
                render(animate: true)
            }
            if settings.showConnectivityAlerts {
                let conn = connectivityMonitor.read()
                if let prev = lastConnectivity, prev != conn {
                    if conn.isScreenMirroring != prev.isScreenMirroring {
                        submit(Activity(
                            id: "mirroring",
                            kind: .system,
                            title: conn.isScreenMirroring ? "螢幕鏡像已開啟" : "螢幕鏡像已結束",
                            detail: conn.isScreenMirroring ? "目前顯示器處於鏡像模式" : "已恢復獨立顯示",
                            ttl: 3.5
                        ))
                    }
                    if conn.isHotspotSharing != prev.isHotspotSharing {
                        submit(Activity(
                            id: "hotspot",
                            kind: .system,
                            title: conn.isHotspotSharing ? "網路共享已開啟" : "網路共享已關閉",
                            detail: conn.isHotspotSharing ? "熱點介面（bridge100）運作中" : "已停止分享網路",
                            ttl: 3.5
                        ))
                    }
                }
                lastConnectivity = conn
            }
        }
        if settings.topMenuBarMode, let screen = NSScreen.main {
            let nextMaxX = leftMenuMonitor.frontmostMenuMaxX(in: screen.frame)
            if nextMaxX != lastLeftMenuMaxX {
                lastLeftMenuMaxX = nextMaxX
                render(animate: true)
            }
        }
        if now - lastBatteryPoll >= 3 {
            lastBatteryPoll = now
            if let next = BatteryState.read() {
                battery = next
                if settings.showBatteryAlerts, let event = batteryTracker.update(percent: next.percent, ac: next.ac) {
                    switch event {
                    case .pluggedIn(let p):
                        submit(Activity(id: "battery-charge", kind: .battery, title: "充電中", detail: "已接上電源 · 目前電量 \(p)%", progress: Double(p) / 100, ttl: 4.5))
                    case .unplugged(let p):
                        submit(Activity(id: "battery", kind: .battery, title: "電池供電", detail: "剩餘電量 \(p)%", progress: Double(p) / 100, ttl: 3.5))
                    case .lowBattery(let p, let critical):
                        submit(Activity(id: "battery-low", kind: .battery, title: critical ? "電量嚴重不足" : "電量偏低", detail: "剩餘 \(p)%，建議立即接上電源", progress: Double(p) / 100, ttl: 7))
                    }
                }
            }
        }
    }

    private func show(_ b: BatteryState) {
        submit(Activity(id: "battery", kind: .battery, title: b.ac ? "已接上電源" : "電池供電", detail: "目前電量 \(b.percent)%", progress: Double(b.percent) / 100, ttl: 6))
    }
    @objc private func showBattery() {
        if let b = BatteryState.read() { show(b) } else { submit(Activity(id: "battery", kind: .system, title: "無可用電池資訊", ttl: 5)) }
    }
    private func playTimerAlarm() {
        stopTimerAlarm()
        let tone = settings.alarmTone
        guard tone != .silent else { return }
        if let sound = loadToneSound(tone) {
            sound.loops = true
            sound.play()
            alarmSound = sound
            DispatchQueue.main.asyncAfter(deadline: .now() + 12.0) { [weak self] in
                if self?.alarmSound === sound { self?.stopTimerAlarm() }
            }
            return
        }
        NSSound.beep()
    }
    private func previewAlarmTone(_ tone: AlarmTone) {
        previewSound?.stop()
        previewSound = nil
        guard tone != .silent else { return }
        if let sound = loadToneSound(tone) {
            sound.loops = false
            sound.play()
            previewSound = sound
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                if self?.previewSound === sound {
                    sound.stop()
                    self?.previewSound = nil
                }
            }
            return
        }
        NSSound.beep()
    }
    private func loadToneSound(_ tone: AlarmTone) -> NSSound? {
        for path in tone.soundPaths {
            if FileManager.default.fileExists(atPath: path),
               let sound = NSSound(contentsOfFile: path, byReference: true) {
                return sound
            }
        }
        return nil
    }
    private func stopTimerAlarm() {
        alarmSound?.stop()
        alarmSound = nil
        viewModel.isAlarmRinging = false
    }
    private func startTimer(label: String, minutes: Int) {
        startTimer(label: label, seconds: TimeInterval(minutes * 60))
    }
    private func startTimer(label: String, seconds: TimeInterval) {
        stopTimerAlarm()
        showShelf = false
        let t = IslandTimer(label: label, duration: seconds, now: now)
        activeTimer = t
        lastTimerText = t.formattedRemaining(now: now)
        render(animate: true)
    }
    @objc private func openRecognizeMePrefPane() {
        if !recognizeMe.openPrefPane() {
            openRecognizeMeSetup()
        }
    }
    @objc private func openRecognizeMeSetup() {
        if !recognizeMe.openSetup() {
            submit(Activity(id: "rm-missing", kind: .face, title: "未找到 RecognizeMe.app", detail: "請確認已安裝至 /Applications/RecognizeMe.app", ttl: 4))
        }
    }
    @objc private func openRecognizeMeAlternate() {
        if !recognizeMe.openAddAlternate() {
            submit(Activity(id: "rm-missing", kind: .face, title: "未找到 RecognizeMe.app", detail: "請確認已安裝至 /Applications/RecognizeMe.app", ttl: 4))
        }
    }
    @objc private func startRecognizeMeAgent() {
        if recognizeMe.startBackgroundAgent() {
            submit(Activity(id: "rm-agent", kind: .face, title: "RecognizeMe 已啟動", detail: "背景人臉辨識服務執行中", ttl: 3))
        } else {
            submit(Activity(id: "rm-missing", kind: .face, title: "未找到 RecognizeMe.app", detail: "請確認已安裝至 /Applications/RecognizeMe.app", ttl: 4))
        }
    }
    @objc private func stopRecognizeMeAgent() {
        recognizeMe.stopAgent()
        submit(Activity(id: "rm-agent", kind: .face, title: "RecognizeMe 已停止", detail: "背景服務已關閉", ttl: 2.5))
    }
    @objc private func previewFaceID() {
        recognizeMe.runPreviewSequence { [weak self] event in
            self?.handleFaceEvent(event, isPreview: true)
        }
    }
    @objc private func openPreferences() {
        if preferencesController == nil {
            preferencesController = PreferencesWindowController(
                settings: settings,
                launchManager: launchManager,
                recognizeMe: recognizeMe,
                hasAccessibilityPermission: { [weak self] in self?.leftMenuMonitor.hasPermission ?? false },
                onRequestAccessibility: { [weak self] in self?.requestAccessibilityPermission() },
                hasCalendarPermission: { [weak self] in self?.calendarMonitor.isAuthorized ?? false },
                onRequestCalendarAccess: { [weak self] done in
                    self?.calendarMonitor.requestAccess { granted in
                        if granted { self?.refreshCalendar(force: true) }
                        done(granted)
                    }
                },
                onPreviewAlarmTone: { [weak self] tone in self?.previewAlarmTone(tone) },
                onPreviewFaceID: { [weak self] in self?.previewFaceID() }
            )
        }
        preferencesController?.show()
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
    private func extendTimerOneMinute() {
        guard activeTimer != nil else { return }
        activeTimer?.extend(by: 60, now: now)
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
    @objc private func toggleShelf() {
        showClipboard = false
        showAudioOutputs = false
        showScratchpad = false
        panel.allowsKeyFocus = false
        showShelf.toggle()
        expanded = showShelf
        render(animate: true)
    }
    @objc private func toggleClipboard() {
        showShelf = false
        showAudioOutputs = false
        showScratchpad = false
        panel.allowsKeyFocus = false
        showClipboard.toggle()
        expanded = showClipboard
        render(animate: true)
    }
    @objc private func toggleAudioOutputs() {
        showShelf = false
        showClipboard = false
        showScratchpad = false
        panel.allowsKeyFocus = false
        showAudioOutputs.toggle()
        if showAudioOutputs {
            audioOutputDevices = audioMonitor.listOutputDevices()
            micMuteState = audioMonitor.readInputMicMute()
        }
        expanded = showAudioOutputs
        render(animate: true)
    }
    @objc private func toggleScratchpad() {
        showShelf = false
        showClipboard = false
        showAudioOutputs = false
        showScratchpad.toggle()
        expanded = showScratchpad
        panel.allowsKeyFocus = showScratchpad
        render(animate: true)
        if showScratchpad {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
    }
    private func updateScratchpad(_ text: String) {
        scratchpadStore.update(text)
        scratchpadPersistence.save(scratchpadStore.text)
    }
    private func copyScratchpad() {
        guard scratchpadStore.hasContent else { return }
        clipboardMonitor.copyBack(scratchpadStore.text)
        showScratchpad = false
        expanded = false
        panel.allowsKeyFocus = false
        submit(Activity(id: "clipboard-copied", kind: .system, title: "便條已複製", detail: "共 \(scratchpadStore.characterCount) 字", ttl: 2.2))
        render(animate: true)
    }
    private func clearScratchpad() {
        scratchpadStore.clear()
        scratchpadPersistence.save("")
        viewModel.scratchpadText = ""
        render(animate: false)
    }
    private func refreshCalendar(force: Bool) {
        guard settings.showCalendarAlerts else {
            if upcomingMeeting != nil {
                upcomingMeeting = nil
                render(animate: true)
            }
            return
        }
        let next = calendarMonitor.nextImminentMeeting()
        if force || next != upcomingMeeting {
            upcomingMeeting = next
            render(animate: true)
        }
    }
    private func joinUpcomingMeeting() {
        guard let urlStr = upcomingMeeting?.meetingURL, let url = URL(string: urlStr) else { return }
        NSWorkspace.shared.open(url)
        expanded = false
        render(animate: true)
    }
    private func openCalendarApp() {
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        }
        expanded = false
        render(animate: true)
    }
    private func openTrashOrStorage() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/"))
        expanded = false
        render(animate: true)
    }
    private func dismissUpcomingMeeting() {
        if let id = upcomingMeeting?.id {
            calendarMonitor.dismiss(eventID: id)
        }
        upcomingMeeting = nil
        expanded = false
        render(animate: true)
    }
    private func selectAudioOutput(_ deviceID: UInt32) {
        let targetName = audioOutputDevices.first(where: { $0.id == deviceID })?.name ?? "音訊輸出"
        if audioMonitor.setDefaultOutputDevice(deviceID) {
            audioOutputDevices = audioMonitor.listOutputDevices()
            lastAudio = audioMonitor.read()
            showAudioOutputs = false
            expanded = false
            submit(Activity(id: "audio-output", kind: .system, title: targetName, detail: "已切換預設音訊輸出", ttl: 2.6))
            render(animate: true)
        }
    }
    @objc private func toggleMicMute() {
        guard let next = audioMonitor.toggleInputMicMute() else { return }
        micMuteState = next
        submit(Activity(
            id: "mic-mute",
            kind: .system,
            title: next.isMuted ? "麥克風已靜音" : "麥克風已開啟",
            detail: next.deviceName,
            ttl: 2.6
        ))
        render(animate: true)
    }
    private func copyClipboardEntry(_ entry: ClipboardEntry) {
        clipboardMonitor.copyBack(entry.text)
        showClipboard = false
        expanded = false
        submit(Activity(id: "clipboard-copied", kind: .system, title: "已拷貝至剪貼簿", detail: entry.preview, ttl: 2.2))
        render(animate: true)
    }
    private func openClipboardURL(_ entry: ClipboardEntry) {
        guard entry.isURL, let url = URL(string: entry.text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        showClipboard = false
        expanded = false
        NSWorkspace.shared.open(url)
        render(animate: true)
    }
    private func startPomodoroBreak() {
        stopTimerAlarm()
        store.remove("timer-done")
        updateDisplay()
        startTimer(label: "短休", minutes: 5)
    }
    private func toggleClipboardPin(_ id: String) {
        clipboardMonitor.togglePin(id: id)
        render(animate: false)
    }
    private func removeClipboardEntry(_ id: String) {
        clipboardMonitor.remove(id: id)
        render(animate: false)
    }
    private func clearClipboardHistory() {
        clipboardMonitor.clear(keepPinned: true)
        if clipboardMonitor.store.isEmpty {
            showClipboard = false
            expanded = false
        }
        render(animate: true)
    }
    private func setSystemOutputVolume(_ value: Double) {
        let clamped = Float(min(1, max(0, value)))
        if audioMonitor.setOutputVolume(clamped) {
            lastAudio = audioMonitor.read()
            viewModel.outputVolume = Double(lastAudio?.volume ?? clamped)
            viewModel.outputMuted = lastAudio?.isMuted ?? false
        }
    }
    private func toggleSystemOutputMute() {
        if audioMonitor.toggleOutputMute() {
            lastAudio = audioMonitor.read()
            viewModel.outputVolume = Double(lastAudio?.volume ?? 0)
            viewModel.outputMuted = lastAudio?.isMuted ?? false
        }
    }
    private func copyCalcResult(_ result: String) {
        clipboardMonitor.copyBack(result)
        submit(Activity(id: "clipboard-copied", kind: .system, title: "計算結果已複製", detail: result, ttl: 2.2))
        render(animate: true)
    }
    private func copyScreenshotImage() {
        guard let shot = activeScreenshot, let img = NSImage(contentsOfFile: shot.path) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([img])
        dismissScreenshot()
        submit(Activity(id: "clipboard-copied", kind: .system, title: "截圖已複製", detail: shot.name, ttl: 2.4))
    }
    private func airDropScreenshot() {
        guard let shot = activeScreenshot, let svc = NSSharingService(named: .sendViaAirDrop) else { return }
        let url = URL(fileURLWithPath: shot.path)
        dismissScreenshot()
        NSApp.activate(ignoringOtherApps: true)
        svc.perform(withItems: [url])
    }
    private func addScreenshotToShelf() {
        guard let shot = activeScreenshot else { return }
        _ = shelf.add(paths: [shot.path], now: now)
        dismissScreenshot()
        showShelf = true
        expanded = true
        render(animate: true)
    }
    private func trashScreenshot() {
        guard let shot = activeScreenshot else { return }
        let url = URL(fileURLWithPath: shot.path)
        try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        dismissScreenshot()
        submit(Activity(id: "screenshot-trash", kind: .system, title: "截圖已移至垃圾桶", detail: shot.name, ttl: 2.4))
    }
    private func dismissScreenshot() {
        activeScreenshot = nil
        activeScreenshotExpiry = 0
        expanded = false
        expandedByHover = false
        render(animate: true)
    }
    @objc private func toggleKeepAwake() {
        if keepAwake.isActive {
            disableKeepAwake()
        } else if keepAwake.enable(durationSeconds: nil, now: now) {
            submit(Activity(id: "keep-awake", kind: .system, title: "已開啟防休眠", detail: "螢幕將保持喚醒狀態", ttl: 3))
            render(animate: true)
        }
    }
    @objc private func keepAwake30m() {
        if keepAwake.enable(durationSeconds: 30 * 60, now: now) {
            submit(Activity(id: "keep-awake", kind: .system, title: "防休眠 30 分鐘", detail: "倒數結束後自動恢復休眠", ttl: 3))
            render(animate: true)
        }
    }
    @objc private func keepAwake60m() {
        if keepAwake.enable(durationSeconds: 60 * 60, now: now) {
            submit(Activity(id: "keep-awake", kind: .system, title: "防休眠 1 小時", detail: "倒數結束後自動恢復休眠", ttl: 3))
            render(animate: true)
        }
    }
    @objc private func disableKeepAwake() {
        guard keepAwake.isActive else { return }
        keepAwake.disable()
        submit(Activity(id: "keep-awake", kind: .system, title: "已關閉防休眠", detail: "已恢復系統自動休眠", ttl: 2.5))
        render(animate: true)
    }
    private func removeShelfItem(id: String) {
        shelf.remove(id: id)
        if shelf.isEmpty && !isDragHovered {
            showShelf = false
            expanded = false
        }
        render(animate: true)
    }
    private func clearShelf() {
        shelf.clear()
        showShelf = false
        expanded = false
        render(animate: true)
    }
    private func airDropShelfItems() {
        let urls = shelf.items.map { URL(fileURLWithPath: $0.path) }
        guard !urls.isEmpty, let svc = NSSharingService(named: .sendViaAirDrop) else { return }
        NSApp.activate(ignoringOtherApps: true)
        svc.perform(withItems: urls)
    }
    private func revealActiveDownload() {
        guard let dl = activeDownload else { return }
        let url = URL(fileURLWithPath: dl.filePath)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        dismissActiveDownload()
    }
    private func openActiveDownload() {
        guard let dl = activeDownload else { return }
        let url = URL(fileURLWithPath: dl.filePath)
        NSWorkspace.shared.open(url)
        dismissActiveDownload()
    }
    private func dismissActiveDownload() {
        activeDownload = nil
        activeDownloadExpiry = 0
        expanded = false
        expandedByHover = false
        render(animate: true)
    }
    @objc private func volumeMounted(_ note: Notification) {
        guard sessionActive, settings.showVolumeMountAlerts,
              let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
        let name = (note.userInfo?["NSWorkspaceVolumeLocalizedNameKey"] as? String) ?? url.lastPathComponent
        pendingRevealURL = url
        submit(Activity(id: "volume-mount", kind: .system, title: name, detail: "外接磁碟已掛載 · 點擊開啟", ttl: 4.5))
    }
    @objc private func volumeUnmounted(_ note: Notification) {
        guard sessionActive, settings.showVolumeMountAlerts else { return }
        let name = (note.userInfo?["NSWorkspaceVolumeLocalizedNameKey"] as? String)
            ?? (note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)?.lastPathComponent
            ?? "外接磁碟"
        submit(Activity(id: "volume-unmount", kind: .system, title: name, detail: "外接磁碟已安全退出", ttl: 3.5))
    }
    private func handlePointerHover(_ hovering: Bool) {
        hoverWorkItem?.cancel()
        hoverWorkItem = nil
        guard settings.hoverToPeek, sessionActive, !hiddenForFaceEnrollment, !isDragHovered else { return }
        if hovering && !expanded {
            let work = DispatchWorkItem { [weak self] in
                guard let self = self, self.settings.hoverToPeek, !self.expanded, !self.isDragHovered else { return }
                self.expanded = true
                self.expandedByHover = true
                self.render(animate: true)
            }
            hoverWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        } else if !hovering && expanded && expandedByHover && !showShelf {
            let work = DispatchWorkItem { [weak self] in
                guard let self = self, self.expanded, self.expandedByHover, !self.isDragHovered else { return }
                self.expanded = false
                self.expandedByHover = false
                self.render(animate: true)
            }
            hoverWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }
    }
    private func syncOutsideClickMonitor() {
        let shouldMonitor = expanded && settings.clickOutsideToCollapse && !isDragHovered
        if shouldMonitor && outsideClickMonitor == nil {
            outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self = self, self.expanded, !self.isDragHovered else { return }
                    let mouse = NSEvent.mouseLocation
                    if self.panel.isVisible && self.panel.frame.contains(mouse) {
                        let local = NSPoint(x: mouse.x - self.panel.frame.origin.x, y: mouse.y - self.panel.frame.origin.y)
                        if self.dropContainer.activeHitRect.insetBy(dx: -8, dy: -8).contains(local) {
                            return
                        }
                    }
                    self.showShelf = false
                    self.showClipboard = false
                    self.showAudioOutputs = false
                    self.showScratchpad = false
                    self.panel.allowsKeyFocus = false
                    self.expanded = false
                    self.expandedByHover = false
                    self.render(animate: true)
                }
            }
        } else if !shouldMonitor, let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }
    @objc private func clearActivities() {
        stopTimerAlarm()
        store.clear()
        shelf.clear()
        activeDownload = nil
        activeDownloadExpiry = 0
        showShelf = false
        expanded = false
        updateDisplay()
        render(animate: true)
    }
    @objc private func toggle() {
        if activeFaceEvent != nil {
            activeFaceEvent = nil
            activeFaceExpiry = 0
            autoExpandedForFace = false
            expanded = false
            render(animate: true)
            return
        }
        if alarmSound != nil {
            stopTimerAlarm()
            store.remove("timer-done")
            updateDisplay()
            return
        }
        if let first = displayed.first,
           first.id == "volume-mount",
           let targetURL = pendingRevealURL {
            pendingRevealURL = nil
            store.remove(first.id)
            updateDisplay()
            NSWorkspace.shared.open(targetURL)
            return
        }
        expandedByHover = false
        if showScratchpad {
            showScratchpad = false
            panel.allowsKeyFocus = false
            expanded = false
            render(animate: true)
            return
        }
        if showAudioOutputs {
            showAudioOutputs = false
            expanded = false
            render(animate: true)
            return
        }
        if showClipboard {
            showClipboard = false
            expanded = false
            render(animate: true)
            return
        }
        if showShelf {
            showShelf = false
            expanded = false
            render(animate: true)
            return
        }
        if !expanded && displayed.isEmpty && activeTimer == nil && nowPlaying == nil && !shelf.isEmpty && !settings.showIdleDashboard {
            showShelf = true
            expanded = true
            render(animate: true)
            return
        }
        expanded.toggle()
        if expanded && settings.showIdleDashboard {
            latestPerf = perfReader.read()
            latestNetSpeed = networkReader.read(now: now)
            latestDisk = DiskSpaceReader.readRoot()
            micMuteState = audioMonitor.readInputMicMute()
            lastPerfPoll = now
        }
        render(animate: true)
    }
    @objc private func toggleVisibility() { hiddenByUser.toggle(); render(animate: false) }
    @objc private func toggleTopMenuBarMode() {
        settings.topMenuBarMode.toggle()
        syncMenuCheckmarks()
        render(animate: true)
    }
    @objc private func toggleAutoRecollapse() {
        settings.autoRecollapseRightBar.toggle()
        rightCollapser?.autoRecollapseEnabled = settings.autoRecollapseRightBar
        if !settings.autoRecollapseRightBar { rightCollapser?.cancelAutoRecollapse() }
        syncMenuCheckmarks()
    }
    @objc private func selectAlarmTone(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let tone = AlarmTone(rawValue: raw) else { return }
        settings.alarmTone = tone
        syncMenuCheckmarks()
    }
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
        guard sessionActive, settings.topMenuBarMode else { return }
        if let screen = NSScreen.main {
            lastLeftMenuMaxX = leftMenuMonitor.frontmostMenuMaxX(in: screen.frame)
        }
        render(animate: true)
    }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func screenChanged(_ note: Notification) { render(animate: false) }
    private func applySessionState(_ state: LockScreenSessionState) {
        let nextMode = LockScreenDisplayPolicy.resolve(state: state, showOnLockScreen: settings.showOnLockScreen)
        let prevMode = surfaceMode
        surfaceMode = nextMode

        if nextMode == .hidden {
            if state.isSleeping {
                stopTimerAlarm()
            }
            appliedSurfaceMode = nil
            fixedSpace?.orderOut(panel)
            if let monitor = outsideClickMonitor { NSEvent.removeMonitor(monitor); outsideClickMonitor = nil }
            recordSurfaceDiagnostics(state: state)
            return
        }

        if nextMode == .lockScreen {
            if prevMode != .lockScreen {
                // 進入鎖定畫面：收合桌面互動卡片並關閉滑鼠點擊攔截，避免干擾 loginwindow 密碼輸入焦點。
                expanded = false
                expandedByHover = false
                autoExpandedForFace = false
                showShelf = false
                showClipboard = false
                showAudioOutputs = false
                showScratchpad = false
                panel.allowsKeyFocus = false
                panel.ignoresMouseEvents = true
                if let monitor = outsideClickMonitor { NSEvent.removeMonitor(monitor); outsideClickMonitor = nil }
            }
            render(animate: prevMode != .hidden)
            recordSurfaceDiagnostics(state: state)
            return
        }

        // 回到一般桌面（.desktop）
        panel.ignoresMouseEvents = false
        if prevMode != .desktop {
            battery = BatteryState.read()
            // 從鎖定畫面解鎖回到桌面時，短暫清除殘留鎖定態人臉事件（已驗證綠勾除外，保留 1.2 秒回饋）。
            if let face = activeFaceEvent, face.phase != .candidate {
                activeFaceEvent = nil
                activeFaceExpiry = 0
            } else if activeFaceEvent?.phase == .candidate {
                activeFaceExpiry = min(activeFaceExpiry, now + 1.2)
            }
        }
        render(animate: prevMode == .lockScreen)
        recordSurfaceDiagnostics(state: state)
    }

    // 寫入非敏感顯示狀態診斷檔（僅含工作階段旗標與視窗上架狀態），供除錯核對鎖定畫面呈現。
    private func recordSurfaceDiagnostics(state: LockScreenSessionState) {
        let modeName: String
        switch surfaceMode {
        case .desktop: modeName = "desktop"
        case .lockScreen: modeName = "lockScreen"
        case .hidden: modeName = "hidden"
        }
        let payload: [String: Any] = [
            "surfaceMode": modeName,
            "isScreenLocked": state.isScreenLocked,
            "isScreenSaverActive": state.isScreenSaverActive,
            "isLockUIShowing": lockScreenMonitor.lastLockUIShowing,
            "isSleeping": state.isSleeping,
            "isConsoleActive": state.isConsoleActive,
            "windowNumber": panel.windowNumber,
            "nsVisible": panel.isVisible,
            "onscreen": fixedSpace?.isWindowOnscreen(panel) ?? false,
            "timestamp": Date().timeIntervalSince1970
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) else { return }
        let dir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches/LegacyIsland", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: dir.appendingPathComponent("surface-state.json"), options: .atomic)
    }
    private func displayID(_ screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
    @objc private func moveToMainDisplay() {
        lastDisplayID = nil
        render(animate: false)
    }

    private func resolveCapsuleMode() -> TopCapsuleMode {
        if activeFaceEvent != nil { return .face }
        if activeDownload != nil { return .timer } // 收合 160pt 精簡進度環膠囊，展開 316×112pt 完整顯示檔名與按鈕
        if activeScreenshot != nil { return .screenshot }
        if showScratchpad { return .scratchpad }
        if showAudioOutputs { return .audioOutputs }
        if showClipboard { return .clipboard }
        if showShelf || isDragHovered { return .shelf }
        if !displayed.isEmpty { return .activity }
        if activeTimer != nil && nowPlaying != nil { return .splitMusicTimer }
        if activeTimer != nil { return .timer }
        if nowPlaying != nil { return .music }
        if upcomingMeeting != nil { return .meeting }
        if !shelf.isEmpty { return .shelf }
        return .idle
    }

    private func render(animate: Bool) {
        guard surfaceMode != .hidden, !hiddenByUser, !hiddenForFaceEnrollment else {
            appliedSurfaceMode = nil
            fixedSpace?.orderOut(panel)
            if let monitor = outsideClickMonitor { NSEvent.removeMonitor(monitor); outsideClickMonitor = nil }
            return
        }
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
        else { appliedSurfaceMode = nil; fixedSpace?.orderOut(panel); return }

        lastDisplayID = display.id
        lastTimerText = activeTimer?.formattedRemaining(now: now) ?? ""

        // 鎖定畫面模式：置頂居中呈現於獨立 Space（level = 401），搭配 CGSOrderWindow 強制合成上架。
        if surfaceMode == .lockScreen {
            let canvasW = min(display.screenFrame.width, Self.canvasSize.width)
            let canvasH = min(display.screenFrame.height, Self.canvasSize.height)
            let canvasFrame = CGRect(
                x: (display.screenFrame.midX - canvasW / 2).rounded(),
                y: display.screenFrame.maxY - canvasH,
                width: canvasW,
                height: canvasH
            )
            if canvasFrame != lastCanvasFrame {
                lastCanvasFrame = canvasFrame
                panel.setFrame(canvasFrame, display: true)
            }
            let lockPillSize: CGSize
            if let face = activeFaceEvent, face.phase != .stopped {
                lockPillSize = CGSize(width: 196, height: 32)
            } else if activeTimer != nil || nowPlaying != nil {
                lockPillSize = CGSize(width: 164, height: 30)
            } else {
                lockPillSize = CGSize(width: 132, height: 28)
            }
            panel.ignoresMouseEvents = true
            panel.allowsKeyFocus = false
            dropContainer.restrictHitTesting = false
            dropContainer.activeHitRect = .zero

            syncViewModel(
                insideNotch: false,
                notchWidth: nil,
                pillSize: lockPillSize,
                topPadding: 6,
                useFixedCanvas: true,
                visible: true,
                animate: animate && appliedSurfaceMode == .lockScreen
            )
            panel.layoutIfNeeded()
            panel.displayIfNeeded()
            let needPin = (appliedSurfaceMode != .lockScreen) || !panel.isVisible || (fixedSpace?.isWindowOnscreen(panel) == false)
            if needPin {
                fixedSpace?.pinToLockScreen(panel)
                appliedSurfaceMode = .lockScreen
            }
            CATransaction.flush()
            // SwiftUI 在下一輪 RunLoop 才會提交 @Published 視圖更新；補做一次強制繪製與上架確認。
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.surfaceMode == .lockScreen, !self.hiddenByUser, !self.hiddenForFaceEnrollment else { return }
                self.panel.layoutIfNeeded()
                self.panel.displayIfNeeded()
                if self.fixedSpace?.isWindowOnscreen(self.panel) == false {
                    self.fixedSpace?.pinToLockScreen(self.panel)
                }
                CATransaction.flush()
                self.recordSurfaceDiagnostics(state: self.lockScreenMonitor.state)
            }
            return
        }

        let capsuleMode = resolveCapsuleMode()
        let hasLiveContent = capsuleMode != .idle
        panel.ignoresMouseEvents = false

        if display.notch == nil && settings.topMenuBarMode {
            let leftMax = leftMenuMonitor.frontmostMenuMaxX(in: display.screenFrame)
            lastLeftMenuMaxX = leftMax
            guard let layout = IslandPlacement.topCenteredLayout(
                in: display,
                expanded: expanded,
                mode: capsuleMode,
                secondaryCount: max(0, displayed.count - 1),
                leftMenuMaxX: leftMax,
                idleWidth: CGFloat(settings.idleCapsuleWidth)
            ) else { appliedSurfaceMode = nil; fixedSpace?.orderOut(panel); return }

            // 固定透明大畫布對齊螢幕最頂正中央；所有寬高伸縮與圓角過衝皆由 SwiftUI 彈簧在畫布內 60fps 完成。
            let canvasW = min(display.screenFrame.width, Self.canvasSize.width)
            let canvasH = min(display.screenFrame.height, Self.canvasSize.height)
            let canvasFrame = CGRect(
                x: (display.screenFrame.midX - canvasW / 2).rounded(),
                y: display.screenFrame.maxY - canvasH,
                width: canvasW,
                height: canvasH
            )
            if canvasFrame != lastCanvasFrame {
                lastCanvasFrame = canvasFrame
                panel.setFrame(canvasFrame, display: true)
            }

            let topPad = max(0, display.screenFrame.maxY - layout.frame.maxY)
            // 全螢幕 App 隱藏選單列時（visibleFrame.maxY 與 screenFrame.maxY 幾乎重合），依設定自動隱藏閒置膠囊以免遮擋影片。
            let isFullScreenHiddenBar = abs(display.screenFrame.maxY - display.visibleFrame.maxY) < 4
            let hiddenForFullScreen = settings.hideIdleInFullScreen && !expanded && capsuleMode == .idle && isFullScreenHiddenBar
            let shouldShowPill = !layout.hiddenForLeftMenu && !hiddenForFullScreen

            // 計算膠囊在畫布內部的 AppKit 座標（原點在左下角），供點擊穿透與拖放感應使用。
            let hitX = (canvasW - layout.frame.width) / 2
            let hitY = canvasH - topPad - layout.frame.height
            dropContainer.restrictHitTesting = true
            dropContainer.activeHitRect = shouldShowPill
                ? CGRect(x: hitX, y: hitY, width: layout.frame.width, height: layout.frame.height)
                : .zero

            syncViewModel(
                insideNotch: false,
                notchWidth: nil,
                pillSize: layout.frame.size,
                topPadding: topPad,
                useFixedCanvas: true,
                visible: shouldShowPill,
                animate: animate && appliedSurfaceMode == .desktop && panel.isVisible
            )
            if appliedSurfaceMode != .desktop || !panel.isVisible {
                fixedSpace?.pinToDesktop(panel)
                appliedSurfaceMode = .desktop
            }
            syncOutsideClickMonitor()
        } else {
            guard let frame = IslandPlacement.frame(
                in: display,
                expanded: expanded,
                hasActivity: hasLiveContent,
                secondaryCount: max(0, displayed.count - 1)
            ) else { appliedSurfaceMode = nil; fixedSpace?.orderOut(panel); return }
            lastCanvasFrame = .zero
            dropContainer.restrictHitTesting = false
            dropContainer.activeHitRect = .zero
            syncViewModel(
                insideNotch: display.notch != nil && !hasLiveContent && !expanded,
                notchWidth: display.notch?.width,
                pillSize: frame.size,
                topPadding: 0,
                useFixedCanvas: false,
                visible: true,
                animate: animate && appliedSurfaceMode == .desktop && panel.isVisible
            )
            let animated = animate && appliedSurfaceMode == .desktop && panel.isVisible && !IslandMotion.reduceMotion
            NSAnimationContext.runAnimationGroup { context in
                context.duration = animated ? 0.24 : 0
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                panel.animator().setFrame(frame, display: true)
            }
            if appliedSurfaceMode != .desktop || !panel.isVisible {
                fixedSpace?.pinToDesktop(panel)
                appliedSurfaceMode = .desktop
            }
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        stopTimerAlarm()
        keepAwake.disable()
        lockScreenMonitor.stop()
        fixedSpace?.teardown()
        hotkeyManager?.unregisterAll()
        if let monitor = outsideClickMonitor { NSEvent.removeMonitor(monitor); outsideClickMonitor = nil }
        hoverWorkItem?.cancel()
        rightCollapser?.cancelAutoRecollapse()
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
