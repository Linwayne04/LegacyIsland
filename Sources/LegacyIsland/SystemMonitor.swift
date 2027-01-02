#if os(macOS)
import AppKit
import CoreAudio
import CoreGraphics
import CoreWLAN
import Darwin
import Foundation
import IOKit
import IOKit.pwr_mgt
import IslandCore

// 透過公開 CoreAudio 介面監測 macOS 原生音訊輸出裝置、靜音與音量變化（無需額外權限）。
struct AudioOutputSnapshot: Equatable {
    let deviceID: AudioDeviceID
    let deviceName: String
    let isBluetooth: Bool
    let volume: Float? // 0.0 ... 1.0
    let isMuted: Bool
}

final class SystemAudioMonitor {
    private var savedMicVolumeBeforeMute: Float = 0.75

    func read() -> AudioOutputSnapshot? {
        guard let deviceID = defaultDeviceID(selector: kAudioHardwarePropertyDefaultOutputDevice) else { return nil }
        let name = readDeviceName(deviceID) ?? "音訊輸出"
        let isBT = isBluetoothDevice(deviceID)
        let muted = readMute(deviceID, scope: kAudioObjectPropertyScopeOutput)
        let vol = readVolume(deviceID, scope: kAudioObjectPropertyScopeOutput)
        return AudioOutputSnapshot(deviceID: deviceID, deviceName: name, isBluetooth: isBT, volume: vol, isMuted: muted)
    }

    // 列出所有可用的 macOS CoreAudio 音訊輸出裝置，供靈動島一鍵切換（揚聲器、AirPods、藍牙、USB、HDMI、AirPlay）。
    func listOutputDevices() -> [AudioOutputDeviceItem] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &dataSize) == noErr,
              dataSize > 0 else { return [] }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &dataSize, &ids) == noErr else {
            return []
        }

        let currentDefault = defaultDeviceID(selector: kAudioHardwarePropertyDefaultOutputDevice)
        var items: [AudioOutputDeviceItem] = []
        for id in ids where id != 0 {
            guard hasOutputChannels(id) else { continue }
            let name = readDeviceName(id) ?? "音訊輸出 \(id)"
            let transport = readTransportKind(id)
            items.append(AudioOutputDeviceItem(
                id: id,
                name: name,
                transport: transport,
                isDefault: id == currentDefault
            ))
        }
        return AudioDeviceSorter.sorted(items)
    }

    // 透過公開 CoreAudio API 切換系統預設音訊輸出裝置。
    @discardableResult
    func setDefaultOutputDevice(_ deviceID: AudioDeviceID) -> Bool {
        var mutableID = deviceID
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, size, &mutableID) == noErr
    }

    // 調整預設音訊輸出裝置音量（0.0...1.0），同時自動解除靜音。
    @discardableResult
    func setOutputVolume(_ scalar: Float) -> Bool {
        guard let deviceID = defaultDeviceID(selector: kAudioHardwarePropertyDefaultOutputDevice) else { return false }
        var clamped = Float32(min(1, max(0, scalar)))
        let size = UInt32(MemoryLayout<Float32>.size)
        var ok = false
        for element in [kAudioObjectPropertyElementMain, 1, 2] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: element
            )
            var settable: DarwinBoolean = false
            if AudioObjectHasProperty(deviceID, &addr),
               AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr,
               settable.boolValue {
                if AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &clamped) == noErr {
                    ok = true
                }
            }
        }
        if ok && clamped > 0.005 {
            var unmute: UInt32 = 0
            for element in [kAudioObjectPropertyElementMain, 1] {
                var addr = AudioObjectPropertyAddress(
                    mSelector: kAudioDevicePropertyMute,
                    mScope: kAudioObjectPropertyScopeOutput,
                    mElement: element
                )
                var settable: DarwinBoolean = false
                if AudioObjectHasProperty(deviceID, &addr),
                   AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr,
                   settable.boolValue {
                    _ = AudioObjectSetPropertyData(deviceID, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &unmute)
                }
            }
        }
        return ok
    }

    // 一鍵切換預設音訊輸出裝置靜音。
    @discardableResult
    func toggleOutputMute() -> Bool {
        guard let deviceID = defaultDeviceID(selector: kAudioHardwarePropertyDefaultOutputDevice) else { return false }
        let currentlyMuted = readMute(deviceID, scope: kAudioObjectPropertyScopeOutput)
        var nextVal: UInt32 = currentlyMuted ? 0 : 1
        let size = UInt32(MemoryLayout<UInt32>.size)
        for element in [kAudioObjectPropertyElementMain, 1] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: element
            )
            var settable: DarwinBoolean = false
            if AudioObjectHasProperty(deviceID, &addr),
               AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr,
               settable.boolValue {
                if AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &nextVal) == noErr {
                    return true
                }
            }
        }
        return false
    }

    // 讀取預設輸入麥克風靜音狀態（優先查詢硬體 Mute，不支援時以輸入音量 == 0 判斷）。
    func readInputMicMute() -> InputMicMuteState? {
        guard let deviceID = defaultDeviceID(selector: kAudioHardwarePropertyDefaultInputDevice) else { return nil }
        let name = readDeviceName(deviceID) ?? "內建麥克風"
        if hasSettableProperty(deviceID, selector: kAudioDevicePropertyMute, scope: kAudioObjectPropertyScopeInput) {
            let muted = readMute(deviceID, scope: kAudioObjectPropertyScopeInput)
            return InputMicMuteState(deviceName: name, isMuted: muted, canMute: true)
        }
        if let vol = readVolume(deviceID, scope: kAudioObjectPropertyScopeInput) {
            let canSet = hasSettableProperty(deviceID, selector: kAudioDevicePropertyVolumeScalar, scope: kAudioObjectPropertyScopeInput)
            return InputMicMuteState(deviceName: name, isMuted: vol <= 0.001, canMute: canSet)
        }
        return InputMicMuteState(deviceName: name, isMuted: false, canMute: false)
    }

    // 一鍵切換預設麥克風靜音／解除靜音（優先使用硬體 Mute，不支援時自動備援調整輸入增益並記憶原音量）。
    func toggleInputMicMute() -> InputMicMuteState? {
        guard let deviceID = defaultDeviceID(selector: kAudioHardwarePropertyDefaultInputDevice) else { return nil }
        let name = readDeviceName(deviceID) ?? "內建麥克風"

        for element in [kAudioObjectPropertyElementMain, 1] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioObjectPropertyScopeInput,
                mElement: element
            )
            var settable: DarwinBoolean = false
            if AudioObjectHasProperty(deviceID, &addr),
               AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr,
               settable.boolValue {
                let currentlyMuted = readMute(deviceID, scope: kAudioObjectPropertyScopeInput)
                var nextVal: UInt32 = currentlyMuted ? 0 : 1
                let size = UInt32(MemoryLayout<UInt32>.size)
                if AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &nextVal) == noErr {
                    return InputMicMuteState(deviceName: name, isMuted: !currentlyMuted, canMute: true)
                }
            }
        }

        // 備援路徑：部分內建音效卡僅開放 Input Volume Scalar，透過 0.0 與先前音量切換實現等效靜音。
        for element in [kAudioObjectPropertyElementMain, 1] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeInput,
                mElement: element
            )
            var settable: DarwinBoolean = false
            if AudioObjectHasProperty(deviceID, &addr),
               AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr,
               settable.boolValue {
                let cur = readVolume(deviceID, scope: kAudioObjectPropertyScopeInput) ?? 0.75
                let nextMuted = cur > 0.001
                if nextMuted {
                    savedMicVolumeBeforeMute = max(0.25, cur)
                }
                var targetVol: Float32 = nextMuted ? 0.0 : savedMicVolumeBeforeMute
                let size = UInt32(MemoryLayout<Float32>.size)
                if AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &targetVol) == noErr {
                    return InputMicMuteState(deviceName: name, isMuted: nextMuted, canMute: true)
                }
            }
        }

        return readInputMicMute()
    }

    private func defaultDeviceID(selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID) == noErr,
              deviceID != 0 else { return nil }
        return deviceID
    }

    private func hasOutputChannels(_ deviceID: AudioDeviceID) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &addr, 0, nil, &dataSize) == noErr,
              dataSize >= UInt32(MemoryLayout<AudioBufferList>.size) else { return false }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(dataSize), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &dataSize, raw) == noErr else { return false }
        let bufferList = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        var channels: UInt32 = 0
        for buf in bufferList {
            channels += buf.mNumberChannels
        }
        return channels > 0
    }

    private func readTransportKind(_ deviceID: AudioDeviceID) -> AudioTransportKind {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &transport) == noErr else { return .other }
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: return .builtIn
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return .bluetooth
        case kAudioDeviceTransportTypeUSB: return .usb
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return .hdmi
        case kAudioDeviceTransportTypeAirPlay: return .airPlay
        default: return .other
        }
    }

    private func hasSettableProperty(_ deviceID: AudioDeviceID, selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope) -> Bool {
        for element in [kAudioObjectPropertyElementMain, 1] {
            var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
            var settable: DarwinBoolean = false
            if AudioObjectHasProperty(deviceID, &addr),
               AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr,
               settable.boolValue {
                return true
            }
        }
        return false
    }

    private func readDeviceName(_ deviceID: AudioDeviceID) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var nameRef: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &nameRef) { ptr in
            AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, ptr)
        }
        guard status == noErr, let cfStr = nameRef else { return nil }
        return cfStr as String
    }

    private func isBluetoothDevice(_ deviceID: AudioDeviceID) -> Bool {
        readTransportKind(deviceID) == .bluetooth
    }

    private func readMute(_ deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Bool {
        for element in [kAudioObjectPropertyElementMain, 1] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: scope,
                mElement: element
            )
            guard AudioObjectHasProperty(deviceID, &addr) else { continue }
            var muted: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &muted) == noErr {
                return muted != 0
            }
        }
        return false
    }

    private func readVolume(_ deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Float? {
        for element in [kAudioObjectPropertyElementMain, 1] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: scope,
                mElement: element
            )
            guard AudioObjectHasProperty(deviceID, &addr) else { continue }
            var vol: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &vol) == noErr {
                return min(1, max(0, vol))
            }
        }
        return nil
    }
}

// 動態載入 DisplayServices 讀取內建螢幕亮度（0.0...1.0），不支援的顯示器靜默返回 nil。
final class DisplayBrightnessMonitor {
    private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private let getBrightness: GetBrightnessFn?

    init() {
        if let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
           let sym = dlsym(handle, "DisplayServicesGetBrightness") {
            getBrightness = unsafeBitCast(sym, to: GetBrightnessFn.self)
        } else {
            getBrightness = nil
        }
    }

    func read(displayID: CGDirectDisplayID = CGMainDisplayID()) -> Float? {
        guard let fn = getBrightness else { return nil }
        var value: Float = -1
        guard fn(displayID, &value) == 0, value.isFinite, value >= 0, value <= 1.05 else { return nil }
        return min(1, max(0, value))
    }
}

// 透過公開 CoreWLAN 監測 Wi-Fi 開關與目前連線 SSID。
struct WiFiSnapshot: Equatable {
    let powerOn: Bool
    let ssid: String?
}

final class WiFiMonitor {
    func read() -> WiFiSnapshot? {
        guard let iface = CWWiFiClient.shared().interface() else { return nil }
        let power = iface.powerOn()
        let ssid = power ? iface.ssid() : nil
        return WiFiSnapshot(powerOn: power, ssid: ssid)
    }
}

// 唯讀監測 macOS 專注模式／勿擾模式（整合 Assertions.json、ModeConfigurations.json 與 ControlCenter 狀態列視窗三通道）。
final class FocusMonitor {
    private let assertionsPath: String
    private let modeConfigPath: String
    private var lastFileStamp: String?
    private var customModeNames: [String: String] = [:]
    private var lastAssertionState: FocusAssertionState = .inactive
    private var notificationOverride: Bool?
    private(set) var current: FocusAssertionState = .inactive

    init() {
        let baseHome: String
        if geteuid() == 0, let console = Self.consoleUserHome() {
            baseHome = console
        } else {
            baseHome = NSHomeDirectory()
        }
        let dbDir = (baseHome as NSString).appendingPathComponent("Library/DoNotDisturb/DB")
        assertionsPath = (dbDir as NSString).appendingPathComponent("Assertions.json")
        modeConfigPath = (dbDir as NSString).appendingPathComponent("ModeConfigurations.json")
        if let cfgData = FileManager.default.contents(atPath: modeConfigPath) {
            customModeNames = FocusAssertionParser.parseModeNames(cfgData)
        }
    }

    private static func consoleUserHome() -> String? {
        var st = stat()
        guard stat("/dev/console", &st) == 0,
              let pw = getpwuid(st.st_uid),
              let dir = pw.pointee.pw_dir else { return nil }
        return String(cString: dir)
    }

    func applyDistributedHint(active: Bool) {
        notificationOverride = active
        _ = read(force: true)
    }

    // 透過 ControlCenter 狀態列視窗偵測專注模式圖示是否亮起（不需額外權限，即時反應）。
    private func isFocusMenuBarItemVisible() -> Bool {
        // 若使用者選擇「永遠顯示於選單列」，不能單憑視窗存在判斷開啟，改依賴 Assertions.json 與通知。
        if let ccDefaults = UserDefaults(suiteName: "com.apple.controlcenter"),
           ccDefaults.bool(forKey: "NSStatusItem Visible FocusModes") {
            return false
        }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for w in list {
            let layer = w[kCGWindowLayer as String] as? Int ?? -1
            guard layer == 25 else { continue }
            let name = w[kCGWindowName as String] as? String ?? ""
            if name == "FocusModes" {
                return true
            }
        }
        return false
    }

    // 綜合 Assertions.json（精確模式名稱）與 ControlCenter 狀態列指示（即時不延遲）。
    func read(force: Bool = false) -> FocusAssertionState {
        if let attrs = try? FileManager.default.attributesOfItem(atPath: assertionsPath) {
            let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            let inode = (attrs[.systemFileNumber] as? NSNumber)?.int64Value ?? 0
            let stamp = "\(inode):\(size):\(mtime)"
            if force || lastFileStamp != stamp {
                lastFileStamp = stamp
                if let data = FileManager.default.contents(atPath: assertionsPath),
                   let parsed = FocusAssertionParser.parse(data, customNames: customModeNames) {
                    lastAssertionState = parsed
                    notificationOverride = nil
                }
            }
        }

        if lastAssertionState.isActive {
            current = lastAssertionState
            return current
        }

        if isFocusMenuBarItemVisible() || notificationOverride == true {
            current = FocusAssertionState(isActive: true, modeIdentifier: nil, displayName: "專注模式")
            return current
        }

        current = .inactive
        return current
    }
}

// 透過 libproc（動態解析 proc_listallpids / proc_pidpath）輕量掃描是否正在執行 macOS 原生螢幕錄製，不啟動子程序。
final class ScreenRecordingMonitor {
    private typealias ListAllPidsFn = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Int32
    private typealias PidPathFn = @convention(c) (Int32, UnsafeMutableRawPointer?, UInt32) -> Int32

    private let listAllPids: ListAllPidsFn?
    private let pidPath: PidPathFn?
    private let maxPathLen = 4096 // PROC_PIDPATHINFO_MAXSIZE

    init() {
        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
        listAllPids = dlsym(rtldDefault, "proc_listallpids").map { unsafeBitCast($0, to: ListAllPidsFn.self) }
        pidPath = dlsym(rtldDefault, "proc_pidpath").map { unsafeBitCast($0, to: PidPathFn.self) }
    }

    func isRecording() -> Bool {
        guard let listAllPids = listAllPids, let pidPath = pidPath else { return false }
        let estimated = listAllPids(nil, 0)
        guard estimated > 0 else { return false }
        var pids = [Int32](repeating: 0, count: Int(estimated) + 64)
        let bytes = pids.withUnsafeMutableBytes { buf in
            listAllPids(buf.baseAddress, Int32(buf.count))
        }
        guard bytes > 0 else { return false }
        let count = Int(bytes) / MemoryLayout<Int32>.size
        var pathBuf = [CChar](repeating: 0, count: maxPathLen)
        for i in 0..<count {
            let pid = pids[i]
            guard pid > 0 else { continue }
            let len = pathBuf.withUnsafeMutableBytes { buf in
                pidPath(pid, buf.baseAddress, UInt32(maxPathLen))
            }
            if len > 0 {
                let path = String(cString: pathBuf)
                // 原生螢幕錄製由 /usr/sbin/screencapture 啟動（常駐執行直到停止錄影）。
                if path == "/usr/sbin/screencapture" {
                    return true
                }
            }
        }
        return false
    }
}

// 輕量監控使用者 ~/Downloads 目錄的進行中瀏覽器下載（結合官方 NSProgress 檔案訂閱、xattr 進度與 Safari Info.plist）。
final class DownloadsFolderMonitor {
    private let downloadsURL: URL
    private var tracker = DownloadTracker()
    private var lastDirMtime: Date?
    private var lastFullScan: TimeInterval = 0
    private var hasActivePartial = false

    // 官方 Foundation Progress 檔案訂閱器（與 Finder / Dock 下載堆疊使用同一套即時進度通道，無需完整磁碟存取權限）。
    private var progressSubscriber: Any?
    private let progressLock = NSLock()
    private var liveProgressByPath: [String: Progress] = [:]
    private var pendingProgressEvent = false

    init() {
        let baseHome: String
        if geteuid() == 0, let console = Self.consoleUserHome() {
            baseHome = console
        } else {
            baseHome = NSHomeDirectory()
        }
        downloadsURL = URL(fileURLWithPath: baseHome).appendingPathComponent("Downloads", isDirectory: true)
        installProgressSubscriber()
    }

    deinit {
        if let sub = progressSubscriber {
            Progress.removeSubscriber(sub)
        }
    }

    private func installProgressSubscriber() {
        progressSubscriber = Progress.addSubscriber(forFileURL: downloadsURL) { [weak self] progress in
            guard let self = self else { return {} }
            let key = (progress.fileURL?.standardizedFileURL.path)
                ?? (progress.userInfo[.fileURLKey] as? URL)?.standardizedFileURL.path
                ?? UUID().uuidString
            self.progressLock.lock()
            self.liveProgressByPath[key] = progress
            self.pendingProgressEvent = true
            self.progressLock.unlock()
            return { [weak self] in
                guard let self = self else { return }
                self.progressLock.lock()
                self.liveProgressByPath.removeValue(forKey: key)
                // 檔案進度取消訂閱（通常代表下載完成並改名／解壓）：強制下一次輪詢立刻全掃描，不錯過完成事件。
                self.pendingProgressEvent = true
                self.progressLock.unlock()
            }
        }
    }

    private static func consoleUserHome() -> String? {
        var st = stat()
        guard stat("/dev/console", &st) == 0,
              let pw = getpwuid(st.st_uid),
              let dir = pw.pointee.pw_dir else { return nil }
        return String(cString: dir)
    }

    private func snapshotLiveProgress() -> (map: [String: Progress], hadEvent: Bool) {
        progressLock.lock()
        var resolved: [String: Progress] = [:]
        for (key, prog) in liveProgressByPath {
            let liveKey = (prog.fileURL?.standardizedFileURL.path)
                ?? (prog.userInfo[.fileURLKey] as? URL)?.standardizedFileURL.path
                ?? key
            resolved[liveKey] = prog
        }
        let hadEvent = pendingProgressEvent
        pendingProgressEvent = false
        progressLock.unlock()
        return (resolved, hadEvent)
    }

    // 讀取 macOS 系統／Safari 寫入的 com.apple.progress.fractionCompleted 擴充屬性（0.0...1.0）。
    private static func readXattrProgress(atPath path: String) -> Double? {
        let attrName = "com.apple.progress.fractionCompleted"
        let size = getxattr(path, attrName, nil, 0, 0, 0)
        guard size > 0, size <= 128 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        let read = getxattr(path, attrName, &buf, size, 0, 0)
        guard read > 0 else { return nil }
        if let str = String(bytes: buf.prefix(read), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           let val = Double(str), val.isFinite, val >= 0, val <= 1 {
            return val
        }
        return nil
    }

    private static func hasQuarantineXattr(atPath path: String) -> Bool {
        getxattr(path, "com.apple.quarantine", nil, 0, 0, 0) > 0
    }

    func poll(now: TimeInterval) -> DownloadTrackerEvent {
        let progressSnap = snapshotLiveProgress()
        let liveMap = progressSnap.map
        let hasSubscribedProgress = !liveMap.isEmpty

        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: downloadsURL.path),
              let mtime = attrs[.modificationDate] as? Date else {
            return .idle
        }
        // 無進行中下載、無待完成寬限追蹤、無 NSProgress 事件且目錄未變更時每 4 秒輕量巡檢一次，其餘略過以省電。
        if !hasActivePartial && !hasSubscribedProgress && !progressSnap.hadEvent && lastDirMtime == mtime && (now - lastFullScan) < 4.0 {
            return .idle
        }
        lastDirMtime = mtime
        lastFullScan = now

        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isPackageKey, .fileSizeKey, .totalFileSizeKey, .contentModificationDateKey]
        guard let urls = try? fm.contentsOfDirectory(
            at: downloadsURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return .idle
        }

        let wallNow = Date()
        let downloadsStdPath = downloadsURL.standardizedFileURL.path
        var entries: [DownloadFileEntry] = []
        entries.reserveCapacity(urls.count)
        for url in urls {
            let stdPath = url.standardizedFileURL.path
            let name = url.lastPathComponent
            let lower = name.lowercased()
            let isPartial = DownloadFileEntry.partialSuffixes.contains { lower.hasSuffix($0) }
            var sizeBytes: Int64 = 0
            var totalBytes: Int64? = nil
            var explicitProgress: Double? = nil
            var newestMod: Date? = nil
            var hasError = false
            var isDirectory = false
            var isActiveTransfer = false
            var isExplicitlyPaused = false

            if isPartial && lower.hasSuffix(".download") {
                let meta = Self.readSafariDownloadPackage(at: url, fm: fm)
                sizeBytes = meta.sizeBytes
                totalBytes = meta.totalBytes
                newestMod = meta.newestModDate
                hasError = meta.hasError
                if meta.hasError {
                    isExplicitlyPaused = true
                }
            } else if let values = try? url.resourceValues(forKeys: Set(keys)) {
                sizeBytes = Int64(values.fileSize ?? values.totalFileSize ?? 0)
                newestMod = values.contentModificationDate
                isDirectory = (values.isDirectory == true && values.isPackage != true)
            }

            // 精確比對 NSProgress 檔案路徑：僅允許完全相同路徑，或 .download 套件內部子路徑（加 "/" 邊界），
            // 絕不以目錄前綴（~/Downloads）或無斜線前綴誤套到已完成檔案或其他舊檔案上。
            let matchedProgress: Progress? = liveMap[stdPath] ?? (isPartial ? liveMap.first(where: { key, _ in
                key != downloadsStdPath && key.hasPrefix(stdPath + "/")
            })?.value : nil)

            if let prog = matchedProgress {
                if prog.completedUnitCount > 0 {
                    sizeBytes = max(sizeBytes, prog.completedUnitCount)
                }
                if prog.totalUnitCount > 0 {
                    totalBytes = prog.totalUnitCount
                }
                let frac = prog.fractionCompleted
                if frac.isFinite && frac >= 0 && frac <= 1 {
                    explicitProgress = frac
                }
                if prog.isCancelled {
                    hasError = true
                    isExplicitlyPaused = true
                } else if prog.isPaused {
                    isExplicitlyPaused = true
                } else if !hasError {
                    newestMod = wallNow
                    if !isPartial && frac < 0.999 {
                        isActiveTransfer = true
                    }
                }
            } else if let xFrac = Self.readXattrProgress(atPath: stdPath) {
                if isPartial {
                    explicitProgress = xFrac
                } else if xFrac < 0.999 {
                    let modAge = newestMod.map { max(0, wallNow.timeIntervalSince($0)) } ?? 0
                    if modAge <= DownloadTracker.staleInitialAgeLimit {
                        explicitProgress = xFrac
                        isActiveTransfer = true
                    }
                }
            }

            let age = newestMod.map { max(0, wallNow.timeIntervalSince($0)) }
            let quarantined = !isPartial && Self.hasQuarantineXattr(atPath: stdPath)
            entries.append(DownloadFileEntry(
                path: url.path,
                name: name,
                sizeBytes: sizeBytes,
                totalBytes: totalBytes,
                explicitProgress: explicitProgress,
                modifiedAgeSeconds: age,
                hasDownloadError: hasError,
                isDirectory: isDirectory,
                isActiveTransfer: isActiveTransfer,
                hasQuarantine: quarantined,
                isExplicitlyPaused: isExplicitlyPaused
            ))
        }

        let event = tracker.update(entries: entries, now: now)
        hasActivePartial = tracker.isMonitoringPendingCompletion
        return event
    }

    private struct SafariDownloadMeta {
        let sizeBytes: Int64
        let totalBytes: Int64?
        let newestModDate: Date?
        let hasError: Bool
    }

    // 讀取 Safari .download 套件內的 Info.plist（取得精確已下載位元組、總大小與暫停／錯誤代碼）及實際檔案最新修改時間。
    private static func readSafariDownloadPackage(at url: URL, fm: FileManager) -> SafariDownloadMeta {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
            return SafariDownloadMeta(sizeBytes: 0, totalBytes: nil, newestModDate: nil, hasError: false)
        }
        if !isDir.boolValue {
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            let sz = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            let mod = attrs?[.modificationDate] as? Date
            return SafariDownloadMeta(sizeBytes: sz, totalBytes: nil, newestModDate: mod, hasError: false)
        }

        var newestMod = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        var diskPayloadBytes: Int64 = 0
        if let items = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) {
            for item in items {
                let vals = try? item.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                if let m = vals?.contentModificationDate {
                    if newestMod == nil || m > newestMod! { newestMod = m }
                }
                if item.lastPathComponent != "Info.plist" {
                    diskPayloadBytes += Int64(vals?.fileSize ?? 0)
                }
            }
        }

        let plistURL = url.appendingPathComponent("Info.plist")
        var plistBytes: Int64 = 0
        var totalBytes: Int64? = nil
        var hasError = false
        if let data = fm.contents(atPath: plistURL.path),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            if let soFar = (plist["DownloadEntryProgressBytesSoFar"] as? NSNumber)?.int64Value, soFar >= 0 {
                plistBytes = soFar
            }
            if let total = (plist["DownloadEntryProgressTotalToLoad"] as? NSNumber)?.int64Value, total > 0 {
                totalBytes = total
            }
            if plist["DownloadEntryErrorCodeDictionaryKey"] != nil {
                hasError = true
            }
        }
        return SafariDownloadMeta(
            sizeBytes: max(diskPayloadBytes, plistBytes),
            totalBytes: totalBytes,
            newestModDate: newestMod,
            hasError: hasError
        )
    }
}

// 透過 IORegistry 唯讀查詢藍牙耳機（AirPods 等）或藍牙週邊電量，免額外系統權限。
enum BluetoothBatteryReader {
    static func readBattery(matching deviceName: String) -> BluetoothBatteryInfo {
        let normalizedTarget = deviceName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedTarget.isEmpty else {
            return BluetoothBatteryInfo(deviceName: deviceName)
        }

        var iter: io_iterator_t = 0
        let matchClasses = ["AppleDeviceManagementHIDEventService", "IOBluetoothDevice"]
        for className in matchClasses {
            guard let matching = IOServiceMatching(className),
                  IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else {
                continue
            }
            defer { IOObjectRelease(iter) }

            var service = IOIteratorNext(iter)
            while service != 0 {
                defer {
                    IOObjectRelease(service)
                    service = IOIteratorNext(iter)
                }
                var propsRef: Unmanaged<CFMutableDictionary>?
                guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                      let dict = propsRef?.takeRetainedValue() as? [String: Any] else {
                    continue
                }
                let product = ((dict["Product"] as? String) ?? (dict["Name"] as? String) ?? "").lowercased()
                guard !product.isEmpty,
                      product.contains(normalizedTarget) || normalizedTarget.contains(product) else {
                    continue
                }
                let single = (dict["BatteryPercent"] as? NSNumber)?.intValue
                let left = (dict["BatteryPercentLeft"] as? NSNumber)?.intValue
                let right = (dict["BatteryPercentRight"] as? NSNumber)?.intValue
                let casePct = (dict["BatteryPercentCase"] as? NSNumber)?.intValue
                if single != nil || left != nil || right != nil || casePct != nil {
                    return BluetoothBatteryInfo(
                        deviceName: deviceName,
                        singlePercent: single,
                        leftPercent: left,
                        rightPercent: right,
                        casePercent: casePct
                    )
                }
            }
        }
        return BluetoothBatteryInfo(deviceName: deviceName)
    }
}

// 輕量偵測原生螢幕鏡像（AirPlay／鏡像顯示器）與個人熱點／網路共享（bridge100）。
struct ConnectivityState: Equatable {
    let isScreenMirroring: Bool
    let isHotspotSharing: Bool
}

final class ConnectivityStatusMonitor {
    func read() -> ConnectivityState {
        let mirroring = CGDisplayIsInMirrorSet(CGMainDisplayID()) != 0
        let hotspot = Self.hasActiveBridge100IPv4()
        return ConnectivityState(isScreenMirroring: mirroring, isHotspotSharing: hotspot)
    }

    private static func hasActiveBridge100IPv4() -> Bool {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return false }
        defer { freeifaddrs(ifaddrPtr) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let iface = current.pointee
            if let namePtr = iface.ifa_name,
               let addrPtr = iface.ifa_addr,
               addrPtr.pointee.sa_family == UInt8(AF_INET),
               (Int32(iface.ifa_flags) & IFF_UP) != 0,
               (Int32(iface.ifa_flags) & IFF_RUNNING) != 0 {
                let name = String(cString: namePtr)
                if name == "bridge100" {
                    return true
                }
            }
            cursor = iface.ifa_next
        }
        return false
    }
}

// 透過官方 IOKit IOPMAssertionCreateWithName 實作防休眠（Keep Awake / Caffeinate），不啟動外部子程序且 App 結束即自動釋放。
final class KeepAwakeController {
    private var assertionID: IOPMAssertionID = 0
    private(set) var isActive = false
    private(set) var expiresAt: TimeInterval?

    deinit {
        disable()
    }

    @discardableResult
    func enable(durationSeconds: TimeInterval? = nil, now: TimeInterval) -> Bool {
        if isActive {
            expiresAt = durationSeconds.map { now + $0 }
            return true
        }
        var id: IOPMAssertionID = 0
        let rc = IOPMAssertionCreateWithName(
            kIOPMAssertionTypeNoDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "LegacyIsland Keep Awake" as CFString,
            &id
        )
        guard rc == kIOReturnSuccess else { return false }
        assertionID = id
        isActive = true
        expiresAt = durationSeconds.map { now + $0 }
        return true
    }

    func disable() {
        guard isActive else { return }
        IOPMAssertionRelease(assertionID)
        assertionID = 0
        isActive = false
        expiresAt = nil
    }

    // 定時檢查是否到期；若到期自動關閉並回傳 true。
    func checkExpiry(now: TimeInterval) -> Bool {
        guard isActive, let exp = expiresAt, now >= exp else { return false }
        disable()
        return true
    }

    func remainingMinutesText(now: TimeInterval) -> String? {
        guard isActive, let exp = expiresAt else { return nil }
        let mins = max(1, Int(ceil((exp - now) / 60.0)))
        return "\(mins)分"
    }
}

// 透過 Darwin host_statistics64、IOAccelerator 與 AppleSMC 讀取即時 CPU、RAM、GPU 與 CPU 溫度
// （僅在展開微儀表板時呼叫，閒置零耗電；不需 sudo、不啟動外部子程序）。
struct SystemPerfSnapshot: Equatable {
    let cpuPercent: Int
    let memoryPercent: Int
    let gpuPercent: Int?
    let cpuTempCelsius: Double?

    init(cpuPercent: Int, memoryPercent: Int, gpuPercent: Int? = nil, cpuTempCelsius: Double? = nil) {
        self.cpuPercent = cpuPercent
        self.memoryPercent = memoryPercent
        self.gpuPercent = gpuPercent
        self.cpuTempCelsius = cpuTempCelsius
    }
}

final class SystemPerfReader {
    private var prevUser: UInt64 = 0
    private var prevSystem: UInt64 = 0
    private var prevIdle: UInt64 = 0
    private var prevNice: UInt64 = 0
    private var smcConn: io_connect_t = 0
    private var cachedTempKey: (fourCC: UInt32, size: UInt32, type: UInt32)?

    init() {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        if svc != 0 {
            defer { IOObjectRelease(svc) }
            var conn: io_connect_t = 0
            if IOServiceOpen(svc, mach_task_self_, 0, &conn) == KERN_SUCCESS {
                smcConn = conn
            }
        }
    }

    deinit {
        if smcConn != 0 {
            IOServiceClose(smcConn)
            smcConn = 0
        }
    }

    func read() -> SystemPerfSnapshot {
        let cpu = readCPUPercent()
        let mem = readMemoryPercent()
        let gpu = readGPUPercent()
        let temp = readCPUTemperature()
        return SystemPerfSnapshot(cpuPercent: cpu, memoryPercent: mem, gpuPercent: gpu, cpuTempCelsius: temp)
    }

    // 透過 IOKit IOAccelerator PerformanceStatistics 讀取即時 GPU 使用率（相容 Intel HD／AMD／Apple Silicon）。
    private func readGPUPercent() -> Int? {
        var iter: io_iterator_t = 0
        guard let matching = IOServiceMatching("IOAccelerator"),
              IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iter) }

        var best: Int? = nil
        var svc = IOIteratorNext(iter)
        while svc != 0 {
            defer {
                IOObjectRelease(svc)
                svc = IOIteratorNext(iter)
            }
            var propsRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(svc, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = propsRef?.takeRetainedValue() as? [String: Any],
                  let perf = dict["PerformanceStatistics"] as? [String: Any] else {
                continue
            }
            for key in ["Device Utilization %", "Renderer Utilization %", "Device Unit 0 Utilization %"] {
                if let num = perf[key] as? NSNumber {
                    let clamped = min(100, max(0, num.intValue))
                    best = best.map { max($0, clamped) } ?? clamped
                    break
                }
            }
        }
        return best
    }

    // 透過標準 80-byte AppleSMC 結構讀取 CPU 封裝／核心溫度（sp78 / flt 皆支援）。
    private func readCPUTemperature() -> Double? {
        guard smcConn != 0 else { return nil }
        if let cached = cachedTempKey, let val = readSMCTemp(fourCC: cached.fourCC, size: cached.size, type: cached.type) {
            return val
        }
        for keyStr in ["TC0D", "TC0P", "TC0E", "TC0F", "TC0H", "TCXC", "TC0C", "TC1C"] {
            let code = Self.fourCC(keyStr)
            guard let info = querySMCKeyInfo(fourCC: code), info.size > 0,
                  let val = readSMCTemp(fourCC: code, size: info.size, type: info.type) else {
                continue
            }
            cachedTempKey = (code, info.size, info.type)
            return val
        }
        return nil
    }

    private func smcCall(_ input: inout [UInt8]) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: 80)
        var outSize = 80
        let rc = IOConnectCallStructMethod(smcConn, 2, &input, 80, &output, &outSize)
        guard rc == KERN_SUCCESS, output[40] == 0 else { return nil }
        return output
    }

    private func querySMCKeyInfo(fourCC: UInt32) -> (size: UInt32, type: UInt32)? {
        var inp = [UInt8](repeating: 0, count: 80)
        Self.writeLE32(&inp, offset: 0, value: fourCC)
        inp[42] = 9 // kSMCGetKeyInfo
        guard let out = smcCall(&inp) else { return nil }
        return (Self.readLE32(out, offset: 28), Self.readLE32(out, offset: 32))
    }

    private func readSMCTemp(fourCC: UInt32, size: UInt32, type: UInt32) -> Double? {
        var req = [UInt8](repeating: 0, count: 80)
        Self.writeLE32(&req, offset: 0, value: fourCC)
        Self.writeLE32(&req, offset: 28, value: size)
        req[42] = 5 // kSMCReadKey
        guard let out = smcCall(&req) else { return nil }

        let temp: Double
        if type == Self.fourCC("sp78"), size >= 2 {
            let raw = Int16(bitPattern: (UInt16(out[48]) << 8) | UInt16(out[49]))
            temp = Double(raw) / 256.0
        } else if type == Self.fourCC("flt "), size >= 4 {
            temp = Double(Float(bitPattern: Self.readLE32(out, offset: 48)))
        } else {
            return nil
        }
        guard temp.isFinite, temp >= 5.0, temp <= 125.0 else { return nil }
        return temp
    }

    private static func fourCC(_ s: String) -> UInt32 {
        var r: UInt32 = 0
        for b in s.utf8.prefix(4) { r = (r << 8) | UInt32(b) }
        return r
    }

    private static func writeLE32(_ buf: inout [UInt8], offset: Int, value: UInt32) {
        buf[offset] = UInt8(value & 0xff)
        buf[offset + 1] = UInt8((value >> 8) & 0xff)
        buf[offset + 2] = UInt8((value >> 16) & 0xff)
        buf[offset + 3] = UInt8((value >> 24) & 0xff)
    }

    private static func readLE32(_ buf: [UInt8], offset: Int) -> UInt32 {
        UInt32(buf[offset])
            | (UInt32(buf[offset + 1]) << 8)
            | (UInt32(buf[offset + 2]) << 16)
            | (UInt32(buf[offset + 3]) << 24)
    }

    private func readCPUPercent() -> Int {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let rc = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }
        guard rc == KERN_SUCCESS else { return 0 }
        let user = UInt64(info.cpu_ticks.0)
        let system = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2)
        let nice = UInt64(info.cpu_ticks.3)
        defer {
            prevUser = user; prevSystem = system; prevIdle = idle; prevNice = nice
        }
        guard prevUser + prevSystem + prevIdle + prevNice > 0 else { return 0 }
        let dUser = user >= prevUser ? user - prevUser : 0
        let dSys = system >= prevSystem ? system - prevSystem : 0
        let dIdle = idle >= prevIdle ? idle - prevIdle : 0
        let dNice = nice >= prevNice ? nice - prevNice : 0
        let total = dUser + dSys + dIdle + dNice
        guard total > 0 else { return 0 }
        let busy = dUser + dSys + dNice
        return min(100, max(0, Int((Double(busy) / Double(total) * 100.0).rounded())))
    }

    private func readMemoryPercent() -> Int {
        let totalBytes = ProcessInfo.processInfo.physicalMemory
        guard totalBytes > 0 else { return 0 }
        var vm = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let rc = withUnsafeMutablePointer(to: &vm) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard rc == KERN_SUCCESS else { return 0 }
        let pageSize = UInt64(vm_kernel_page_size)
        let used = (UInt64(vm.active_count) + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)) * pageSize
        return min(100, max(0, Int((Double(used) / Double(totalBytes) * 100.0).rounded())))
    }
}

// 輕量系統剪貼簿監聽器（僅比對整數 changeCount，且自動跳過密碼管理器標記之機敏資料）。
final class ClipboardMonitor {
    private static let ignoredTypes: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword",
        "de.petermaurer.TransientPasteboardType"
    ]

    private var lastChangeCount: Int
    private(set) var store = ClipboardHistoryStore()

    init() {
        lastChangeCount = NSPasteboard.general.changeCount
    }

    @discardableResult
    func poll(now: TimeInterval) -> Bool {
        let pb = NSPasteboard.general
        let count = pb.changeCount
        guard count != lastChangeCount else { return false }
        lastChangeCount = count
        if let types = pb.types, types.contains(where: { Self.ignoredTypes.contains($0.rawValue) }) {
            return false
        }
        guard let str = pb.string(forType: .string) else { return false }
        return store.record(str, now: now)
    }

    func copyBack(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        lastChangeCount = pb.changeCount
    }

    func togglePin(id: String) {
        store.togglePin(id: id)
    }

    func remove(id: String) {
        store.remove(id: id)
    }

    func clear(keepPinned: Bool = true) {
        store.clear(keepPinned: keepPinned)
    }
}

// 輕量監控 macOS 原生截圖輸出目錄（預設 ~/Desktop，自動尊重 com.apple.screencapture location 偏好設定），
// 僅在目錄 mtime 變動時掃描，零額外系統權限，按下 ⇧⌘3 / ⇧⌘4 立即彈出預覽與一鍵複製／AirDrop／加入托盤。
final class ScreenshotFolderMonitor {
    private let folderURL: URL
    private var tracker = ScreenshotTracker()
    private var lastDirMtime: Date?

    init() {
        let baseHome: String
        if geteuid() == 0, let console = Self.consoleUserHome() {
            baseHome = console
        } else {
            baseHome = NSHomeDirectory()
        }
        if let custom = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"),
           !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let expanded = (custom as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue {
                folderURL = URL(fileURLWithPath: expanded, isDirectory: true)
            } else {
                folderURL = URL(fileURLWithPath: baseHome).appendingPathComponent("Desktop", isDirectory: true)
            }
        } else {
            folderURL = URL(fileURLWithPath: baseHome).appendingPathComponent("Desktop", isDirectory: true)
        }
    }

    private static func consoleUserHome() -> String? {
        var st = stat()
        guard stat("/dev/console", &st) == 0,
              let pw = getpwuid(st.st_uid),
              let dir = pw.pointee.pw_dir else { return nil }
        return String(cString: dir)
    }

    func poll() -> ScreenshotFileEntry? {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: folderURL.path),
              let mtime = attrs[.modificationDate] as? Date else { return nil }
        if lastDirMtime == mtime { return nil }
        lastDirMtime = mtime

        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let urls = try? fm.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let wallNow = Date()
        var entries: [ScreenshotFileEntry] = []
        entries.reserveCapacity(urls.count)
        for url in urls {
            guard let vals = try? url.resourceValues(forKeys: Set(keys)),
                  vals.isRegularFile == true else { continue }
            let sz = Int64(vals.fileSize ?? 0)
            let age = vals.contentModificationDate.map { max(0, wallNow.timeIntervalSince($0)) }
            let isCapture = getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0
            entries.append(ScreenshotFileEntry(
                path: url.path,
                name: url.lastPathComponent,
                sizeBytes: sz,
                modifiedAgeSeconds: age,
                isScreenCaptureMetadata: isCapture
            ))
        }
        return tracker.update(entries: entries)
    }
}
#endif
