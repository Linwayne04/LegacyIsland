#if os(macOS)
import AppKit
import Foundation

// 系統正在播放的媒體資訊快照（透過 MediaRemote 取得）。
struct NowPlayingState: Equatable {
    let title: String
    let artist: String
    let album: String
    let isPlaying: Bool
    let duration: Double
    let elapsed: Double
    let artworkData: Data?

    var progress: Double? {
        guard duration > 0, elapsed >= 0 else { return nil }
        return min(1, max(0, elapsed / duration))
    }
}

// 動態載入系統私有 MediaRemote 框架，提供播放資訊監聽與上一首／播放暫停／下一首控制。
// 所有符號皆經 dlsym 安全解析，缺少符號時靜默降級而不影響主程式運作。
final class NowPlayingMonitor {
    private typealias RegisterFn = @convention(c) (DispatchQueue) -> Void
    private typealias GetInfoFn = @convention(c) (DispatchQueue, @escaping ([String: Any]?) -> Void) -> Void
    private typealias GetIsPlayingFn = @convention(c) (DispatchQueue, @escaping (Bool) -> Void) -> Void
    private typealias SendCommandFn = @convention(c) (UInt32, CFDictionary?) -> Bool

    private let getInfo: GetInfoFn?
    private let getIsPlaying: GetIsPlayingFn?
    private let sendCommand: SendCommandFn?
    private let onChange: (NowPlayingState?) -> Void
    private var latestPlaying = false
    private(set) var current: NowPlayingState?

    // MediaRemote 命令代碼：2 = TogglePlayPause，4 = NextTrack，5 = PreviousTrack。
    private enum Command: UInt32 {
        case togglePlayPause = 2
        case nextTrack = 4
        case previousTrack = 5
    }

    init(onChange: @escaping (NowPlayingState?) -> Void) {
        self.onChange = onChange
        if let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY) {
            if let regSym = dlsym(handle, "MRMediaRemoteRegisterForNowPlayingNotifications") {
                unsafeBitCast(regSym, to: RegisterFn.self)(.main)
            }
            getInfo = dlsym(handle, "MRMediaRemoteGetNowPlayingInfo").map { unsafeBitCast($0, to: GetInfoFn.self) }
            getIsPlaying = dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying").map { unsafeBitCast($0, to: GetIsPlayingFn.self) }
            sendCommand = dlsym(handle, "MRMediaRemoteSendCommand").map { unsafeBitCast($0, to: SendCommandFn.self) }
        } else {
            getInfo = nil
            getIsPlaying = nil
            sendCommand = nil
        }

        let nc = NotificationCenter.default
        let names = [
            "kMRMediaRemoteNowPlayingInfoDidChangeNotification",
            "kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
            "kMRMediaRemoteNowPlayingApplicationDidChangeNotification"
        ]
        for name in names {
            nc.addObserver(self, selector: #selector(refresh), name: Notification.Name(name), object: nil)
        }
        refresh()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc func refresh() {
        guard let getInfo = getInfo else { return }
        if let getIsPlaying = getIsPlaying {
            getIsPlaying(.main) { [weak self] playing in
                self?.latestPlaying = playing
                self?.fetchInfo(using: getInfo)
            }
        } else {
            fetchInfo(using: getInfo)
        }
    }

    private func fetchInfo(using getInfo: GetInfoFn) {
        getInfo(.main) { [weak self] dict in
            guard let self = self else { return }
            guard let dict = dict,
                  let title = dict["kMRMediaRemoteNowPlayingInfoTitle"] as? String,
                  !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                if self.current != nil {
                    self.current = nil
                    self.onChange(nil)
                }
                return
            }
            let artist = (dict["kMRMediaRemoteNowPlayingInfoArtist"] as? String) ?? ""
            let album = (dict["kMRMediaRemoteNowPlayingInfoAlbum"] as? String) ?? ""
            let duration = (dict["kMRMediaRemoteNowPlayingInfoDuration"] as? Double) ?? 0
            let elapsed = (dict["kMRMediaRemoteNowPlayingInfoElapsedTime"] as? Double) ?? 0
            let rate = (dict["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? Double) ?? (self.latestPlaying ? 1 : 0)
            let isPlaying = self.latestPlaying || rate > 0
            let artworkData = dict["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data

            let next = NowPlayingState(
                title: title,
                artist: artist,
                album: album,
                isPlaying: isPlaying,
                duration: duration,
                elapsed: elapsed,
                artworkData: artworkData
            )
            if self.current != next {
                self.current = next
                self.onChange(next)
            }
        }
    }

    func togglePlayPause() {
        _ = sendCommand?(Command.togglePlayPause.rawValue, nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.refresh() }
    }

    func nextTrack() {
        _ = sendCommand?(Command.nextTrack.rawValue, nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.refresh() }
    }

    func previousTrack() {
        _ = sendCommand?(Command.previousTrack.rawValue, nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.refresh() }
    }
}
#endif
