#if os(macOS)
import Carbon
import Foundation

// 透過 macOS 官方 Carbon RegisterEventHotKey 註冊全域快捷鍵（免輔助使用權限、不側錄任何其他按鍵）：
// - ⌃⌥I：展開／收合靈動島
// - ⌃⌥S：開啟／關閉檔案暫存托盤
// - ⌃⌥T：啟動 25 分鐘番茄鐘（進行中則暫停／繼續）
// - ⌃⌥C：開啟／關閉剪貼簿歷史面板
// - ⌃⌥K：切換防休眠模式（Keep Awake）
// - ⌃⌥A：開啟／關閉音訊輸出切換面板
// - ⌃⌥M：一鍵切換麥克風靜音／解除靜音
// - ⌃⌥N：開啟／關閉快速便條（Scratchpad）
final class GlobalHotkeyManager {
    enum Shortcut: UInt32 {
        case toggleIsland = 1
        case toggleShelf = 2
        case toggleTimer = 3
        case toggleClipboard = 4
        case toggleKeepAwake = 5
        case toggleAudioOutputs = 6
        case toggleMicMute = 7
        case toggleScratchpad = 8
    }

    private static let signature: OSType = 0x4C49534C // 'LISL'
    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private let onTrigger: (Shortcut) -> Void
    private var isRegistered = false

    init(onTrigger: @escaping (Shortcut) -> Void) {
        self.onTrigger = onTrigger
    }

    deinit {
        unregisterAll()
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            registerAll()
        } else {
            unregisterAll()
        }
    }

    private func registerAll() {
        guard !isRegistered else { return }
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event = event, let userData = userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr, hotKeyID.signature == GlobalHotkeyManager.signature,
                      let shortcut = Shortcut(rawValue: hotKeyID.id) else {
                    return OSStatus(eventNotHandledErr)
                }
                let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    manager.onTrigger(shortcut)
                }
                return noErr
            },
            1,
            &spec,
            selfPtr,
            &eventHandlerRef
        )
        guard status == noErr else { return }

        let mods = UInt32(controlKey | optionKey)
        let bindings: [(Shortcut, UInt32)] = [
            (.toggleIsland, UInt32(kVK_ANSI_I)),
            (.toggleShelf, UInt32(kVK_ANSI_S)),
            (.toggleTimer, UInt32(kVK_ANSI_T)),
            (.toggleClipboard, UInt32(kVK_ANSI_C)),
            (.toggleKeepAwake, UInt32(kVK_ANSI_K)),
            (.toggleAudioOutputs, UInt32(kVK_ANSI_A)),
            (.toggleMicMute, UInt32(kVK_ANSI_M)),
            (.toggleScratchpad, UInt32(kVK_ANSI_N))
        ]
        for (shortcut, keyCode) in bindings {
            var ref: EventHotKeyRef?
            let hkID = EventHotKeyID(signature: Self.signature, id: shortcut.rawValue)
            if RegisterEventHotKey(keyCode, mods, hkID, GetApplicationEventTarget(), 0, &ref) == noErr,
               let ref = ref {
                hotKeyRefs.append(ref)
            }
        }
        isRegistered = true
    }

    func unregisterAll() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
        isRegistered = false
    }
}
#endif
