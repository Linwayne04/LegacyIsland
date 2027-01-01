#if os(macOS)
import CoreAudio
import CoreGraphics
import CoreWLAN
import Darwin
import Foundation
import IOKit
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
    func read() -> AudioOutputSnapshot? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID) == noErr,
              deviceID != 0 else { return nil }

        let name = readDeviceName(deviceID) ?? "音訊輸出"
        let isBT = isBluetoothDevice(deviceID)
        let muted = readMute(deviceID)
        let vol = readVolume(deviceID)
        return AudioOutputSnapshot(deviceID: deviceID, deviceName: name, isBluetooth: isBT, volume: vol, isMuted: muted)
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
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &transport) == noErr else { return false }
        return transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    private func readMute(_ deviceID: AudioDeviceID) -> Bool {
        for element in [kAudioObjectPropertyElementMain, 1] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioObjectPropertyScopeOutput,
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

    private func readVolume(_ deviceID: AudioDeviceID) -> Float? {
        for element in [kAudioObjectPropertyElementMain, 1] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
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

// 輕量監控使用者 ~/Downloads 目錄的進行中瀏覽器下載（.crdownload / .download / .part）與完成事件。
final class DownloadsFolderMonitor {
    private let downloadsURL: URL
    private var tracker = DownloadTracker()
    private var lastDirMtime: Date?
    private var lastFullScan: TimeInterval = 0
    private var hasActivePartial = false

    init() {
        let baseHome: String
        if geteuid() == 0, let console = Self.consoleUserHome() {
            baseHome = console
        } else {
            baseHome = NSHomeDirectory()
        }
        downloadsURL = URL(fileURLWithPath: baseHome).appendingPathComponent("Downloads", isDirectory: true)
    }

    private static func consoleUserHome() -> String? {
        var st = stat()
        guard stat("/dev/console", &st) == 0,
              let pw = getpwuid(st.st_uid),
              let dir = pw.pointee.pw_dir else { return nil }
        return String(cString: dir)
    }

    func poll(now: TimeInterval) -> DownloadTrackerEvent {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: downloadsURL.path),
              let mtime = attrs[.modificationDate] as? Date else {
            return .idle
        }
        // 無進行中下載且目錄未變更時每 4 秒仍輕量巡檢一次（捕捉使用者續傳既有 .download / .crdownload），其餘直接略過。
        if !hasActivePartial && lastDirMtime == mtime && (now - lastFullScan) < 4.0 {
            return .idle
        }
        lastDirMtime = mtime
        lastFullScan = now

        let keys: [URLResourceKey] = [.isRegularFileKey, .isPackageKey, .fileSizeKey, .totalFileSizeKey, .contentModificationDateKey]
        guard let urls = try? fm.contentsOfDirectory(
            at: downloadsURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return .idle
        }

        let wallNow = Date()
        var entries: [DownloadFileEntry] = []
        entries.reserveCapacity(urls.count)
        for url in urls {
            let name = url.lastPathComponent
            let lower = name.lowercased()
            let isPartial = DownloadFileEntry.partialSuffixes.contains { lower.hasSuffix($0) }
            var sizeBytes: Int64 = 0
            var totalBytes: Int64? = nil
            var newestMod: Date? = nil
            var hasError = false

            if isPartial && lower.hasSuffix(".download") {
                let meta = Self.readSafariDownloadPackage(at: url, fm: fm)
                sizeBytes = meta.sizeBytes
                totalBytes = meta.totalBytes
                newestMod = meta.newestModDate
                hasError = meta.hasError
            } else if let values = try? url.resourceValues(forKeys: Set(keys)) {
                sizeBytes = Int64(values.fileSize ?? values.totalFileSize ?? 0)
                newestMod = values.contentModificationDate
            }
            let age = newestMod.map { max(0, wallNow.timeIntervalSince($0)) }
            entries.append(DownloadFileEntry(
                path: url.path,
                name: name,
                sizeBytes: sizeBytes,
                totalBytes: totalBytes,
                modifiedAgeSeconds: age,
                hasDownloadError: hasError
            ))
        }

        let event = tracker.update(entries: entries, now: now)
        if case .active = event {
            hasActivePartial = true
        } else {
            hasActivePartial = false
        }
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
#endif
