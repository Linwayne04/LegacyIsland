import Foundation

// 音訊輸出裝置的連線類型，用於顯示原生風格圖示與排序（純資料模型，支援跨平台單元測試）。
public enum AudioTransportKind: String, Equatable, Codable {
    case builtIn
    case bluetooth
    case usb
    case hdmi
    case airPlay
    case other

    public var symbolName: String {
        switch self {
        case .builtIn: return "laptopcomputer"
        case .bluetooth: return "headphones"
        case .usb: return "cable.connector"
        case .hdmi: return "display"
        case .airPlay: return "airplayaudio"
        case .other: return "hifispeaker.fill"
        }
    }

    public var sortRank: Int {
        switch self {
        case .bluetooth: return 0
        case .airPlay: return 1
        case .builtIn: return 2
        case .usb: return 3
        case .hdmi: return 4
        case .other: return 5
        }
    }
}

public struct AudioOutputDeviceItem: Equatable, Identifiable {
    public let id: UInt32
    public let name: String
    public let transport: AudioTransportKind
    public let isDefault: Bool

    public init(id: UInt32, name: String, transport: AudioTransportKind, isDefault: Bool) {
        self.id = id
        self.name = name
        self.transport = transport
        self.isDefault = isDefault
    }
}

public struct InputMicMuteState: Equatable {
    public let deviceName: String
    public let isMuted: Bool
    public let canMute: Bool

    public init(deviceName: String, isMuted: Bool, canMute: Bool) {
        self.deviceName = deviceName
        self.isMuted = isMuted
        self.canMute = canMute
    }
}

// 排序規則：目前使用中的預設輸出置頂，其餘依連線類型（藍牙／AirPlay／內建／USB／HDMI）與名稱排序。
public enum AudioDeviceSorter {
    public static func sorted(_ devices: [AudioOutputDeviceItem]) -> [AudioOutputDeviceItem] {
        devices.sorted { lhs, rhs in
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            if lhs.transport.sortRank != rhs.transport.sortRank {
                return lhs.transport.sortRank < rhs.transport.sortRank
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
}
