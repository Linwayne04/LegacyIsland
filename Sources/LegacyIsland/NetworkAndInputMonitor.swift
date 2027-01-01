#if os(macOS)
import AppKit
import Carbon
import Darwin
import Foundation
import IslandCore

// 透過 BSD getifaddrs（AF_LINK / if_data）讀取實體網路介面即時上下行吞吐量（僅展開微儀表板時輪詢，閒置零耗電）。
final class NetworkThroughputReader {
    private var tracker = NetworkThroughputTracker()

    func read(now: TimeInterval) -> NetworkSpeedSnapshot {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return .zero }
        defer { freeifaddrs(ifaddrPtr) }

        var totalRx: UInt64 = 0
        var totalTx: UInt64 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let iface = current.pointee
            if let namePtr = iface.ifa_name,
               let addrPtr = iface.ifa_addr,
               addrPtr.pointee.sa_family == UInt8(AF_LINK),
               (Int32(iface.ifa_flags) & IFF_UP) != 0,
               (Int32(iface.ifa_flags) & IFF_RUNNING) != 0,
               (Int32(iface.ifa_flags) & IFF_LOOPBACK) == 0,
               let dataPtr = iface.ifa_data {
                let name = String(cString: namePtr)
                // 僅統計實體乙太網路／Wi-Fi 介面（en*），避免 utun / awdl / bridge 重複累計流量。
                if name.hasPrefix("en") {
                    let data = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                    totalRx &+= UInt64(data.ifi_ibytes)
                    totalTx &+= UInt64(data.ifi_obytes)
                }
            }
            cursor = iface.ifa_next
        }
        return tracker.update(rxBytes: totalRx, txBytes: totalTx, now: now)
    }
}

// 透過官方 Foundation URLResourceValues 讀取系統磁碟可用空間（支援 APFS 可回收空間估算）。
enum DiskSpaceReader {
    static func readRoot() -> DiskStorageSnapshot? {
        let rootURL = URL(fileURLWithPath: "/")
        guard let vals = try? rootURL.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey
        ]) else { return nil }
        let total = Int64(vals.volumeTotalCapacity ?? 0)
        let free: Int64
        if let important = vals.volumeAvailableCapacityForImportantUsage, important > 0 {
            free = important
        } else {
            free = Int64(vals.volumeAvailableCapacity ?? 0)
        }
        guard total > 0 else { return nil }
        return DiskStorageSnapshot(freeBytes: free, totalBytes: total)
    }
}

// 事件驅動式輸入法切換與 Caps Lock 狀態監聽器：
// - 輸入法切換：監聽官方 Carbon kTISNotifySelectedKeyboardInputSourceChanged，零輪詢。
// - Caps Lock：僅檢查 NSEvent.modifierFlags 的 .capsLock 位元，絕不記錄任何其他按鍵字元。
final class InputSourceAndCapsMonitor {
    private var lastInputSourceID: String?
    private var lastCapsLock: Bool
    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?

    var onInputSourceChanged: ((InputSourceBadge) -> Void)?
    var onCapsLockChanged: ((Bool) -> Void)?

    init() {
        lastCapsLock = NSEvent.modifierFlags.contains(.capsLock)
        lastInputSourceID = Self.readCurrentInputSource()?.identifier
        installObservers()
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
        if let g = globalFlagsMonitor { NSEvent.removeMonitor(g) }
        if let l = localFlagsMonitor { NSEvent.removeMonitor(l) }
    }

    private func installObservers() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(inputSourceDidChange),
            name: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            suspensionBehavior: .deliverImmediately
        )

        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlagsChanged(event.modifierFlags)
        }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlagsChanged(event.modifierFlags)
            return event
        }
    }

    @objc private func inputSourceDidChange() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let badge = Self.readCurrentInputSource() else { return }
            guard badge.identifier != self.lastInputSourceID else { return }
            self.lastInputSourceID = badge.identifier
            self.onInputSourceChanged?(badge)
        }
    }

    private func handleFlagsChanged(_ flags: NSEvent.ModifierFlags) {
        let caps = flags.contains(.capsLock)
        guard caps != lastCapsLock else { return }
        lastCapsLock = caps
        DispatchQueue.main.async { [weak self] in
            self?.onCapsLockChanged?(caps)
        }
    }

    static func readCurrentInputSource() -> InputSourceBadge? {
        guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        let idPtr = TISGetInputSourceProperty(src, kTISPropertyInputSourceID)
        let namePtr = TISGetInputSourceProperty(src, kTISPropertyLocalizedName)
        guard let idPtr = idPtr else { return nil }
        let id = Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String
        let name = namePtr.map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String }
        return InputSourceBadge(identifier: id, localizedName: name)
    }
}
#endif
