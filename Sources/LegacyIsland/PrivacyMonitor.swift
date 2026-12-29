#if os(macOS)
import CoreAudio
import CoreMediaIO
import Foundation

// 系統隱私裝置使用狀態（對應 iPhone 靈動島右側綠點／橘點）。
struct PrivacyState: Equatable {
    let cameraActive: Bool
    let microphoneActive: Bool
    var anyActive: Bool { cameraActive || microphoneActive }
    static let inactive = PrivacyState(cameraActive: false, microphoneActive: false)
}

// 透過公開的 CoreAudio 與 CoreMediaIO 介面查詢目前是否有行程正在使用麥克風或攝影機。
// 不請求攝影機／麥克風存取權限，僅讀取硬體執行狀態旗標。
final class PrivacyMonitor {
    func read() -> PrivacyState {
        PrivacyState(
            cameraActive: isAnyCameraRunning(),
            microphoneActive: isAnyMicrophoneRunning()
        )
    }

    private func isAnyMicrophoneRunning() -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &dataSize) == noErr,
              dataSize > 0 else { return false }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var devices = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &dataSize, &devices) == noErr else {
            return false
        }

        for device in devices {
            // 僅檢查具備輸入串流的音訊裝置（麥克風）。
            var streamAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(device, &streamAddr, 0, nil, &streamSize) == noErr,
                  streamSize > 0 else { continue }

            var runningAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            var isRunning: UInt32 = 0
            var runningSize = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(device, &runningAddr, 0, nil, &runningSize, &isRunning) == noErr,
               isRunning != 0 {
                return true
            }
        }
        return false
    }

    private func isAnyCameraRunning() -> Bool {
        var addr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var dataSize: UInt32 = 0
        var dataUsed: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, &dataSize) == noErr,
              dataSize > 0 else { return false }

        let count = Int(dataSize) / MemoryLayout<CMIODeviceID>.size
        var devices = [CMIODeviceID](repeating: 0, count: count)
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, dataSize, &dataUsed, &devices) == noErr else {
            return false
        }

        for device in devices {
            var runningAddr = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard)
            )
            guard CMIOObjectHasProperty(device, &runningAddr) else { continue }
            var isRunning: UInt32 = 0
            var used: UInt32 = 0
            if CMIOObjectGetPropertyData(device, &runningAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &isRunning) == noErr,
               isRunning != 0 {
                return true
            }
        }
        return false
    }
}
#endif
