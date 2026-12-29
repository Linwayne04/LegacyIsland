#if os(macOS)
import AppKit
import Foundation

// 系統正在播放的媒體資訊快照（透過 MediaRemote 取得，並於缺少封面時補抓常見播放器封面）。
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

// 動態載入系統私有 MediaRemote 框架，提供播放資訊、封面抓取與上一首／播放暫停／下一首控制。
// 所有符號皆經 dlsym 安全解析，缺少符號時靜默降級而不影響主程式運作。
final class NowPlayingMonitor {
    private typealias RegisterFn = @convention(c) (DispatchQueue) -> Void
    private typealias GetInfoFn = @convention(c) (DispatchQueue, @escaping (NSDictionary?) -> Void) -> Void
    private typealias GetIsPlayingFn = @convention(c) (DispatchQueue, @escaping (Bool) -> Void) -> Void
    private typealias SendCommandFn = @convention(c) (UInt32, CFDictionary?) -> Bool
    private typealias GetClientAppFn = @convention(c) (DispatchQueue, @escaping (AnyObject?) -> Void) -> Void

    private let getInfo: GetInfoFn?
    private let getIsPlaying: GetIsPlayingFn?
    private let sendCommand: SendCommandFn?
    private let onChange: (NowPlayingState?) -> Void
    private var latestPlaying = false
    private(set) var current: NowPlayingState?

    // 依 (title, artist) 快取封面，避免同首歌重複呼叫補抓或閃爍。
    private var cachedArtworkTrackKey: String?
    private var cachedArtworkData: Data?
    private var inFlightFallbackKey: String?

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

    private func extractArtworkData(from dict: NSDictionary) -> Data? {
        if let data = dict["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data, !data.isEmpty {
            return data
        }
        if let nsData = dict["kMRMediaRemoteNowPlayingInfoArtworkData"] as? NSData, nsData.length > 0 {
            return Data(referencing: nsData)
        }
        // 部分瀏覽器／播放器只提供 ArtworkURL，不直接附帶位元組。
        if let urlStr = dict["kMRMediaRemoteNowPlayingInfoArtworkURL"] as? String,
           let url = URL(string: urlStr), url.isFileURL,
           let data = try? Data(contentsOf: url), !data.isEmpty {
            return data
        }
        return nil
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
            let duration = (dict["kMRMediaRemoteNowPlayingInfoDuration"] as? NSNumber)?.doubleValue ?? 0
            let baseElapsed = (dict["kMRMediaRemoteNowPlayingInfoElapsedTime"] as? NSNumber)?.doubleValue ?? 0
            let rate = (dict["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? NSNumber)?.doubleValue ?? (self.latestPlaying ? 1 : 0)
            let isPlaying = self.latestPlaying || rate > 0

            // 依 kMRMediaRemoteNowPlayingInfoTimestamp 推算即時播放進度。
            var elapsed = baseElapsed
            if isPlaying, let ts = dict["kMRMediaRemoteNowPlayingInfoTimestamp"] as? Date {
                let delta = Date().timeIntervalSince(ts)
                if delta > 0 && delta < 36000 {
                    elapsed = min(duration > 0 ? duration : baseElapsed + delta, baseElapsed + delta * max(0.5, rate))
                }
            }

            let trackKey = "\(title)|\(artist)|\(album)"
            var artworkData = self.extractArtworkData(from: dict)
            if let fresh = artworkData {
                self.cachedArtworkTrackKey = trackKey
                self.cachedArtworkData = fresh
            } else if self.cachedArtworkTrackKey == trackKey, let cached = self.cachedArtworkData {
                artworkData = cached
            } else {
                self.fetchFallbackArtworkIfNeeded(
                    trackKey: trackKey,
                    artworkURL: dict["kMRMediaRemoteNowPlayingInfoArtworkURL"] as? String
                )
            }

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

    // 當 MediaRemote 未隨字典回傳封面位元組時，針對遠端 ArtworkURL、Spotify 或 Apple Music 非同步補抓一次。
    private func fetchFallbackArtworkIfNeeded(trackKey: String, artworkURL: String?) {
        guard inFlightFallbackKey != trackKey else { return }
        inFlightFallbackKey = trackKey

        // 1. 若字典已有遠端 HTTPS ArtworkURL，直接下載。
        if let urlStr = artworkURL, let url = URL(string: urlStr),
           (url.scheme == "https" || url.scheme == "http") {
            URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
                DispatchQueue.main.async {
                    self?.applyFallbackArtwork(data, for: trackKey)
                }
            }.resume()
            return
        }

        // 2. 非同步向正在執行中的 Spotify（取得 artwork url）或 Music.app（取得 raw data）補抓封面。
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var fetched: Data?
            let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))

            if running.contains("com.spotify.client") {
                if let urlStr = Self.runAppleScript("tell application \"Spotify\" to if player state is playing then return artwork url of current track"),
                   let url = URL(string: urlStr.trimmingCharacters(in: .whitespacesAndNewlines)),
                   (url.scheme == "https" || url.scheme == "http"),
                   let data = try? Data(contentsOf: url), !data.isEmpty {
                    fetched = data
                }
            }
            if fetched == nil && running.contains("com.apple.Music") {
                let script = NSAppleScript(source: "tell application \"Music\" to if player state is playing and (count of artworks of current track) > 0 then return raw data of artwork 1 of current track")
                var err: NSDictionary?
                if let desc = script?.executeAndReturnError(&err), !desc.data.isEmpty {
                    fetched = desc.data
                }
            }

            DispatchQueue.main.async {
                self?.applyFallbackArtwork(fetched, for: trackKey)
            }
        }
    }

    private func applyFallbackArtwork(_ data: Data?, for trackKey: String) {
        if inFlightFallbackKey == trackKey {
            inFlightFallbackKey = nil
        }
        guard let data = data, !data.isEmpty, NSImage(data: data) != nil else { return }
        cachedArtworkTrackKey = trackKey
        cachedArtworkData = data
        guard let cur = current, "\(cur.title)|\(cur.artist)|\(cur.album)" == trackKey else { return }
        let updated = NowPlayingState(
            title: cur.title,
            artist: cur.artist,
            album: cur.album,
            isPlaying: cur.isPlaying,
            duration: cur.duration,
            elapsed: cur.elapsed,
            artworkData: data
        )
        if current != updated {
            current = updated
            onChange(updated)
        }
    }

    private static func runAppleScript(_ source: String) -> String? {
        var err: NSDictionary?
        return NSAppleScript(source: source)?.executeAndReturnError(&err).stringValue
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
