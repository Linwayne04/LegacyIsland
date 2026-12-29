#if os(macOS)
import CoreAudio
import CoreGraphics
import CoreWLAN
import Darwin
import Foundation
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

// 唯讀監測 macOS 專注模式／勿擾模式（僅於 Assertions.json mtime 變更時解析，幾乎零開銷）。
final class FocusMonitor {
    private let filePath: String
    private var lastModified: Date?
    private(set) var current: FocusAssertionState = .inactive

    init() {
        let homePath = (NSHomeDirectory() as NSString).appendingPathComponent("Library/DoNotDisturb/DB/Assertions.json")
        if FileManager.default.fileExists(atPath: homePath) {
            filePath = homePath
        } else if let consoleUser = Self.consoleUserHome() {
            filePath = (consoleUser as NSString).appendingPathComponent("Library/DoNotDisturb/DB/Assertions.json")
        } else {
            filePath = homePath
        }
    }

    private static func consoleUserHome() -> String? {
        var st = stat()
        guard stat("/dev/console", &st) == 0,
              let pw = getpwuid(st.st_uid),
              let dir = pw.pointee.pw_dir else { return nil }
        return String(cString: dir)
    }

    // 僅在檔案更新或首次讀取時解析；回傳最新狀態（若讀不到檔案維持既有值）。
    func read() -> FocusAssertionState {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: filePath),
              let modDate = attrs[.modificationDate] as? Date else {
            return current
        }
        if lastModified == modDate { return current }
        lastModified = modDate
        guard let data = FileManager.default.contents(atPath: filePath),
              let parsed = FocusAssertionParser.parse(data) else {
            return current
        }
        current = parsed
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
#endif
