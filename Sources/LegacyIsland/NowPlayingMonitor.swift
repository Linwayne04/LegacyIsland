#if os(macOS)
import AppKit
import Foundation

struct AccentRGB: Equatable {
    let r: Double
    let g: Double
    let b: Double
}

// 系統正在播放的媒體資訊快照（透過 MediaRemote 取得，並於缺少封面時補抓常見播放器封面與主色）。
struct NowPlayingState: Equatable {
    let title: String
    let artist: String
    let album: String
    let isPlaying: Bool
    let duration: Double
    let elapsed: Double
    let artworkData: Data?
    let accentRGB: AccentRGB?

    var progress: Double? {
        guard duration > 0, elapsed >= 0 else { return nil }
        return min(1, max(0, elapsed / duration))
    }

    static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

// 從專輯封面縮圖萃取柔和提亮的主色，用於點亮動態波形與播放進度條（每換曲僅算一次）。
private enum ArtworkAccentExtractor {
    static func extract(from data: Data?) -> AccentRGB? {
        guard let data = data,
              let image = NSImage(data: data),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let size = 12
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

        var sumR = 0.0, sumG = 0.0, sumB = 0.0, weightSum = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255.0
            let g = Double(pixels[i + 1]) / 255.0
            let b = Double(pixels[i + 2]) / 255.0
            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let sat = maxC > 0 ? (maxC - minC) / maxC : 0
            // 偏好中高飽和且不過暗的像素，避免純黑背景拉暗整個波形顏色。
            let w = 0.15 + sat * 1.4 * maxC
            sumR += r * w
            sumG += g * w
            sumB += b * w
            weightSum += w
        }
        guard weightSum > 0 else { return nil }
        var r = sumR / weightSum
        var g = sumG / weightSum
        var b = sumB / weightSum
        // 確保在深黑靈動島底色上具有足夠明度（至少 0.62 亮度）。
        let luma = 0.299 * r + 0.587 * g + 0.114 * b
        if luma < 0.62 {
            let boost = (0.62 - luma)
            r = min(1.0, r + boost)
            g = min(1.0, g + boost)
            b = min(1.0, b + boost)
        }
        return AccentRGB(r: r, g: g, b: b)
    }
}

// 動態載入系統私有 MediaRemote 框架，提供播放資訊、封面抓取、進度跳轉與上下首控制。
// 所有符號皆經 dlsym 安全解析，缺少符號時靜默降級而不影響主程式運作。
final class NowPlayingMonitor {
    private typealias RegisterFn = @convention(c) (DispatchQueue) -> Void
    private typealias GetInfoFn = @convention(c) (DispatchQueue, @escaping (NSDictionary?) -> Void) -> Void
    private typealias GetIsPlayingFn = @convention(c) (DispatchQueue, @escaping (Bool) -> Void) -> Void
    private typealias SendCommandFn = @convention(c) (UInt32, CFDictionary?) -> Bool
    private typealias SetElapsedFn = @convention(c) (Double) -> Void

    private let getInfo: GetInfoFn?
    private let getIsPlaying: GetIsPlayingFn?
    private let sendCommand: SendCommandFn?
    private let setElapsed: SetElapsedFn?
    private let onChange: (NowPlayingState?) -> Void
    private var latestPlaying = false
    private(set) var current: NowPlayingState?

    // 依 (title, artist, album) 快取封面與主色，避免同首歌重複計算或閃爍。
    private var cachedArtworkTrackKey: String?
    private var cachedArtworkData: Data?
    private var cachedAccentRGB: AccentRGB?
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
            setElapsed = dlsym(handle, "MRMediaRemoteSetElapsedTime").map { unsafeBitCast($0, to: SetElapsedFn.self) }
        } else {
            getInfo = nil
            getIsPlaying = nil
            sendCommand = nil
            setElapsed = nil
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
            let rate = (dict["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? NSNumber)?.doubleValue
            // MediaRemote 暫停時常保留舊的 PlaybackRate = 1.0，因此以 MRMediaRemoteGetNowPlayingApplicationIsPlaying 為準。
            let isPlaying: Bool
            if self.getIsPlaying != nil {
                isPlaying = self.latestPlaying && (rate.map { $0 > 0 } ?? true)
            } else {
                isPlaying = (rate ?? 0) > 0
            }

            var elapsed = baseElapsed
            if isPlaying, let ts = dict["kMRMediaRemoteNowPlayingInfoTimestamp"] as? Date {
                let delta = Date().timeIntervalSince(ts)
                if delta > 0 && delta < 36000 {
                    elapsed = min(duration > 0 ? duration : baseElapsed + delta, baseElapsed + delta * max(0.5, rate ?? 1.0))
                }
            }

            let trackKey = "\(title)|\(artist)|\(album)"
            var artworkData = self.extractArtworkData(from: dict)
            var accent: AccentRGB?
            if let fresh = artworkData {
                if self.cachedArtworkTrackKey != trackKey || self.cachedArtworkData != fresh {
                    self.cachedArtworkTrackKey = trackKey
                    self.cachedArtworkData = fresh
                    self.cachedAccentRGB = ArtworkAccentExtractor.extract(from: fresh)
                }
                accent = self.cachedAccentRGB
            } else if self.cachedArtworkTrackKey == trackKey, let cached = self.cachedArtworkData {
                artworkData = cached
                accent = self.cachedAccentRGB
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
                artworkData: artworkData,
                accentRGB: accent
            )
            if self.current != next {
                self.current = next
                self.onChange(next)
            }
        }
    }

    private func fetchFallbackArtworkIfNeeded(trackKey: String, artworkURL: String?) {
        guard inFlightFallbackKey != trackKey else { return }
        inFlightFallbackKey = trackKey

        if let urlStr = artworkURL, let url = URL(string: urlStr),
           (url.scheme == "https" || url.scheme == "http") {
            URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
                DispatchQueue.main.async {
                    self?.applyFallbackArtwork(data, for: trackKey)
                }
            }.resume()
            return
        }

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
        cachedAccentRGB = ArtworkAccentExtractor.extract(from: data)
        guard let cur = current, "\(cur.title)|\(cur.artist)|\(cur.album)" == trackKey else { return }
        let updated = NowPlayingState(
            title: cur.title,
            artist: cur.artist,
            album: cur.album,
            isPlaying: cur.isPlaying,
            duration: cur.duration,
            elapsed: cur.elapsed,
            artworkData: data,
            accentRGB: cachedAccentRGB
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

    func seek(to fraction: Double) {
        guard let cur = current, cur.duration > 0 else { return }
        let clamped = min(1, max(0, fraction))
        let targetSeconds = clamped * cur.duration
        setElapsed?(targetSeconds)
        // 立即樂觀更新進度條，並於 0.2 秒後與播放器同步。
        let optimistic = NowPlayingState(
            title: cur.title,
            artist: cur.artist,
            album: cur.album,
            isPlaying: cur.isPlaying,
            duration: cur.duration,
            elapsed: targetSeconds,
            artworkData: cur.artworkData,
            accentRGB: cur.accentRGB
        )
        current = optimistic
        onChange(optimistic)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.refresh() }
    }
}
#endif
