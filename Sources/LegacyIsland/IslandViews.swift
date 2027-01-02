#if os(macOS)
import AppKit
import Combine
import SwiftUI
import IslandCore

// 下載活動於靈動島的專屬顯示模型：收合態顯示圓形進度環＋精簡百分比／速率／已暫停，點一下展開跳出完整檔名與檔案操作。
struct DownloadIslandModel: Equatable {
    let fileName: String
    let filePath: String
    let compactStatus: String   // 例如 "42%"、"4.2 MB/s"、"已暫停" 或 "完成"
    let detailText: String      // 例如 "4.2 MB/s · 42.3 MB / 166.3 MB" 或 "已暫停 · 42.3 MB"
    let progress: Double?       // 0.0...1.0（Safari .download 可得精確總量；Chrome/Firefox 無總量時改以動態旋轉環）
    let isPaused: Bool
    let isCompleted: Bool
}

// 持久狀態模型：避免每次狀態更新重建 NSHostingView.rootView，讓 SwiftUI 彈簧物理動畫與過渡全程連續 60fps。
final class IslandViewModel: ObservableObject {
    @Published var activities: [Activity] = []
    @Published var nowPlaying: NowPlayingState?
    @Published var timerState: IslandTimer?
    @Published var timerText: String = ""
    @Published var isAlarmRinging: Bool = false
    @Published var shelfItems: [ShelfItem] = []
    @Published var showShelf: Bool = false
    @Published var isDragHovered: Bool = false
    @Published var privacy: PrivacyState = .inactive
    @Published var isScreenRecording: Bool = false
    @Published var faceEvent: FaceEvent? = nil
    @Published var downloadState: DownloadIslandModel? = nil
    @Published var clipboardEntries: [ClipboardEntry] = []
    @Published var showClipboard: Bool = false
    @Published var audioOutputs: [AudioOutputDeviceItem] = []
    @Published var outputVolume: Double = 0.5
    @Published var outputMuted: Bool = false
    @Published var showAudioOutputs: Bool = false
    @Published var micMuteState: InputMicMuteState? = nil
    @Published var showScratchpad: Bool = false
    @Published var scratchpadText: String = ""
    @Published var upcomingMeeting: UpcomingMeeting? = nil
    @Published var meetingCompactStatus: String = ""
    @Published var meetingDetailText: String = ""
    @Published var activeScreenshot: ScreenshotFileEntry? = nil
    @Published var keepAwakeActive: Bool = false
    @Published var keepAwakeRemaining: String? = nil
    @Published var showIdleDashboard: Bool = true
    @Published var batteryPercent: Int? = nil
    @Published var batteryAC: Bool = false
    @Published var batteryTimeText: String? = nil
    @Published var perf: SystemPerfSnapshot = SystemPerfSnapshot(cpuPercent: 0, memoryPercent: 0)
    @Published var networkSpeed: NetworkSpeedSnapshot = .zero
    @Published var diskStorage: DiskStorageSnapshot? = nil
    @Published var expanded: Bool = false
    @Published var insideNotch: Bool = false
    @Published var notchWidth: CGFloat? = nil
    @Published var pillSize: CGSize = CGSize(width: 100, height: 21)
    @Published var topPadding: CGFloat = 2
    @Published var useFixedCanvas: Bool = true
    @Published var isVisible: Bool = true
    @Published var isLockScreen: Bool = false

    var onToggle: () -> Void = {}
    var onPrevious: () -> Void = {}
    var onPlayPause: () -> Void = {}
    var onNext: () -> Void = {}
    var onSeek: (Double) -> Void = { _ in }
    var onTimerTogglePause: () -> Void = {}
    var onTimerExtendMinute: () -> Void = {}
    var onTimerCancel: () -> Void = {}
    var onRemoveShelfItem: (String) -> Void = { _ in }
    var onClearShelf: () -> Void = {}
    var onAirDropShelf: () -> Void = {}
    var onRevealDownload: () -> Void = {}
    var onOpenDownload: () -> Void = {}
    var onDismissDownload: () -> Void = {}
    var onCopyClipboardEntry: (ClipboardEntry) -> Void = { _ in }
    var onOpenClipboardURL: (ClipboardEntry) -> Void = { _ in }
    var onToggleClipboardPin: (String) -> Void = { _ in }
    var onRemoveClipboardEntry: (String) -> Void = { _ in }
    var onClearClipboard: () -> Void = {}
    var onQuickStartPomodoro: () -> Void = {}
    var onStartPomodoroBreak: () -> Void = {}
    var onQuickStartTimer: (Int) -> Void = { _ in }
    var onQuickToggleShelf: () -> Void = {}
    var onQuickToggleClipboard: () -> Void = {}
    var onQuickToggleKeepAwake: () -> Void = {}
    var onToggleAudioOutputs: () -> Void = {}
    var onSelectAudioOutput: (UInt32) -> Void = { _ in }
    var onSetOutputVolume: (Double) -> Void = { _ in }
    var onToggleOutputMute: () -> Void = {}
    var onToggleMicMute: () -> Void = {}
    var onToggleScratchpad: () -> Void = {}
    var onOpenStorageFinder: () -> Void = {}
    var onScratchpadChanged: (String) -> Void = { _ in }
    var onCopyScratchpad: () -> Void = {}
    var onCopyCalcResult: (String) -> Void = { _ in }
    var onClearScratchpad: () -> Void = {}
    var onJoinMeeting: () -> Void = {}
    var onOpenCalendarApp: () -> Void = {}
    var onDismissMeeting: () -> Void = {}
    var onCopyScreenshot: () -> Void = {}
    var onAirDropScreenshot: () -> Void = {}
    var onAddScreenshotToShelf: () -> Void = {}
    var onTrashScreenshot: () -> Void = {}
    var onDismissScreenshot: () -> Void = {}
}

// 靈動島標準液態彈簧參數（仿 iPhone Dynamic Island 展開過衝與回彈，以及 ControlCenter LiveActivity 動效）。
enum IslandMotion {
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var morph: Animation? {
        reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.74, blendDuration: 0.08)
    }
    static var content: Animation? {
        reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.80, blendDuration: 0.05)
    }
    static var micro: Animation? {
        reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.65, blendDuration: 0.04)
    }
}

// 借鏡 ControlCenter LiveActivityHeightScalingModifier：內容隨外框展開縮放＋微模糊淡入淡出。
private struct LiveActivityBlurScaleModifier: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        content
            .scaleEffect(active ? 1.0 : 0.86, anchor: .top)
            .blur(radius: active ? 0 : 4)
            .opacity(active ? 1 : 0)
    }
}

private extension AnyTransition {
    static var liveActivityMorph: AnyTransition {
        .modifier(
            active: LiveActivityBlurScaleModifier(active: false),
            identity: LiveActivityBlurScaleModifier(active: true)
        )
    }
}

// 音樂播放動態波形（4 條高低律動音訊條，可依專輯封面主色渲染）；系統啟用「減少動態效果」時維持靜態。
struct WaveformView: View {
    let active: Bool
    var tint: Color = .white
    @State private var phase = false

    var body: some View {
        let reduce = IslandMotion.reduceMotion
        HStack(spacing: 2) {
            ForEach(0..<4, id: \.self) { idx in
                let heights: [CGFloat] = active
                    ? (phase ? [4, 11, 6, 10] : [10, 5, 12, 4])
                    : [4, 4, 4, 4]
                Capsule()
                    .fill(tint.opacity(active ? 0.94 : 0.42))
                    .frame(width: 2, height: heights[idx])
                    .animation(
                        active && !reduce
                            ? Animation.easeInOut(duration: 0.36 + Double(idx) * 0.08).repeatForever(autoreverses: true)
                            : .default,
                        value: phase
                    )
            }
        }
        .frame(height: 12)
        .onAppear {
            if active && !reduce { phase = true }
        }
        .onChange(of: active) { playing in
            phase = playing && !reduce
        }
    }
}

// 可點擊／拖曳跳轉的音樂進度條（附已播放與總時長標籤）。
private struct MusicScrubBar: View {
    let progress: Double
    let elapsed: Double
    let duration: Double
    let accent: Color
    let onSeek: (Double) -> Void

    @State private var dragFraction: Double?

    var body: some View {
        let displayed = dragFraction ?? progress
        VStack(spacing: 4) {
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.22)).frame(height: 4)
                    Capsule()
                        .fill(accent)
                        .frame(width: w * CGFloat(min(1, max(0, displayed))), height: 4)
                }
                .frame(height: 12)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            dragFraction = min(1, max(0, Double(value.location.x / w)))
                        }
                        .onEnded { value in
                            let target = min(1, max(0, Double(value.location.x / w)))
                            dragFraction = nil
                            onSeek(target)
                        }
                )
            }
            .frame(height: 12)

            HStack {
                Text(NowPlayingState.formatTime(dragFraction.map { $0 * duration } ?? elapsed))
                Spacer(minLength: 0)
                Text(NowPlayingState.formatTime(duration))
            }
            .font(.system(size: 9, weight: .medium, design: .rounded).monospacedDigit())
            .foregroundColor(.white.opacity(0.58))
        }
    }
}

// 隱私指示燈（攝影機綠點／麥克風橘點／螢幕錄製紅點），具柔和呼吸動效。
struct PrivacyDotsView: View {
    let privacy: PrivacyState
    var isScreenRecording: Bool = false
    @State private var pulse = false

    var body: some View {
        if privacy.anyActive || isScreenRecording {
            let reduce = IslandMotion.reduceMotion
            HStack(spacing: 3) {
                if isScreenRecording {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 6, height: 6)
                        .shadow(color: Color.red.opacity(0.75), radius: pulse ? 3.5 : 1)
                }
                if privacy.cameraActive {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 6, height: 6)
                        .shadow(color: Color.green.opacity(0.65), radius: pulse ? 3 : 1)
                }
                if privacy.microphoneActive {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6, height: 6)
                        .shadow(color: Color.orange.opacity(0.65), radius: pulse ? 3 : 1)
                }
            }
            .scaleEffect(pulse && !reduce ? 1.12 : 0.94)
            .animation(
                reduce ? nil : Animation.easeInOut(duration: 1.1).repeatForever(autoreverses: true),
                value: pulse
            )
            .onAppear { if !reduce { pulse = true } }
        }
    }
}

// 鎖定畫面專屬靈動島膠囊：精簡橫向貼頂配置，顯示鎖頭、RecognizeMe 人臉辨識狀態／動效、計時器或音樂波形，絕不遮擋密碼輸入欄。
private struct LockScreenCapsuleView: View {
    let faceEvent: FaceEvent?
    let timerState: IslandTimer?
    let timerText: String
    let nowPlaying: NowPlayingState?
    let privacy: PrivacyState
    let isScreenRecording: Bool

    @State private var spin = false
    @State private var checkScale: CGFloat = 0.5
    @State private var shakeOffset: CGFloat = 0

    private var activeFace: FaceEvent? {
        guard let f = faceEvent, f.phase != .stopped else { return nil }
        return f
    }

    private var isVerified: Bool {
        activeFace?.phase == .candidate
    }

    private var isRejected: Bool {
        guard let p = activeFace?.phase else { return false }
        return p == .rejected || p == .timeout || p == .error
    }

    private var faceAccent: Color {
        guard let p = activeFace?.phase else { return .white.opacity(0.75) }
        switch p {
        case .preparing, .scanning: return .cyan
        case .enrolling: return Color(red: 0.28, green: 0.86, blue: 0.68)
        case .candidate: return .green
        case .rejected, .timeout, .error: return .red
        case .stopped: return .white
        }
    }

    private var faceStatusLabel: String {
        guard let p = activeFace?.phase else { return "" }
        switch p {
        case .preparing: return "準備中"
        case .scanning: return "人臉辨識"
        case .enrolling: return "註冊中"
        case .candidate: return "已驗證"
        case .rejected: return "未通過"
        case .timeout: return "逾時"
        case .error: return "異常"
        case .stopped: return ""
        }
    }

    var body: some View {
        let reduce = IslandMotion.reduceMotion
        HStack(spacing: 8) {
            Image(systemName: isVerified ? "lock.open.fill" : "lock.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(isVerified ? .green : .white)
                .scaleEffect(isVerified ? checkScale : 1.0)
                .frame(width: 14, alignment: .center)

            Spacer(minLength: 4)

            if let face = activeFace {
                HStack(spacing: 6) {
                    Text(faceStatusLabel)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(faceAccent)
                        .lineLimit(1)

                    ZStack {
                        if face.phase == .preparing || face.phase == .scanning {
                            Circle()
                                .stroke(faceAccent.opacity(0.25), lineWidth: 1.8)
                                .frame(width: 18, height: 18)
                            Circle()
                                .trim(from: 0.05, to: 0.40)
                                .stroke(faceAccent, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                                .frame(width: 18, height: 18)
                                .rotationEffect(.degrees(spin && !reduce ? 360 : 0))
                                .animation(
                                    reduce ? nil : Animation.linear(duration: 0.95).repeatForever(autoreverses: false),
                                    value: spin
                                )
                            Image(systemName: "faceid")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(faceAccent)
                        } else if face.phase == .candidate {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.green)
                                .scaleEffect(checkScale)
                        } else {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.red)
                        }
                    }
                }
                .offset(x: shakeOffset)
            } else if let timer = timerState {
                HStack(spacing: 5) {
                    Image(systemName: timer.isPaused ? "pause.fill" : "timer")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.orange)
                    Text(timerText)
                        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundColor(.orange)
                        .lineLimit(1)
                }
            } else if let np = nowPlaying {
                HStack(spacing: 6) {
                    WaveformView(active: np.isPlaying, tint: .white)
                    if let data = np.artworkData, let img = NSImage(data: data) {
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 16, height: 16)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    } else {
                        Image(systemName: "music.note")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white.opacity(0.85))
                    }
                }
            } else {
                HStack(spacing: 5) {
                    PrivacyDotsView(privacy: privacy, isScreenRecording: isScreenRecording)
                    Image(systemName: "faceid")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.72))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { triggerLockFaceAnimation() }
        .onChange(of: activeFace?.phase) { _ in triggerLockFaceAnimation() }
    }

    private func triggerLockFaceAnimation() {
        let reduce = IslandMotion.reduceMotion
        let p = activeFace?.phase
        spin = (p == .preparing || p == .scanning) && !reduce
        if p == .candidate {
            checkScale = reduce ? 1.0 : 0.45
            withAnimation(IslandMotion.micro) { checkScale = 1.0 }
        } else {
            checkScale = 1.0
        }
        if !reduce && (p == .rejected || p == .timeout || p == .error) {
            withAnimation(.easeInOut(duration: 0.06)) { shakeOffset = -6 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) {
                withAnimation(.easeInOut(duration: 0.06)) { shakeOffset = 6 }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                withAnimation(.easeInOut(duration: 0.06)) { shakeOffset = -3.5 }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.21) {
                withAnimation(IslandMotion.micro) { shakeOffset = 0 }
            }
        } else {
            shakeOffset = 0
        }
    }
}

// iPhone Face ID 風格靈動島控件（支援旋轉掃描環、註冊圓弧進度、綠勾回彈與失敗微震動）。
private struct FaceIDWidgetView: View {
    let event: FaceEvent
    let expanded: Bool
    let privacy: PrivacyState
    let isScreenRecording: Bool

    @State private var spin = false
    @State private var checkScale: CGFloat = 0.5
    @State private var shakeOffset: CGFloat = 0

    private var accentColor: Color {
        switch event.phase {
        case .preparing, .scanning: return .cyan
        case .enrolling: return Color(red: 0.28, green: 0.86, blue: 0.68)
        case .candidate: return .green
        case .rejected, .timeout, .error: return .red
        case .stopped: return .white
        }
    }

    private var titleText: String {
        switch event.phase {
        case .preparing: return "準備攝影機"
        case .enrolling:
            if let p = event.progress { return "註冊人臉 \(Int(p * 100))%" }
            return "註冊人臉"
        case .scanning: return "正在辨識人臉"
        case .candidate: return "辨識通過"
        case .rejected: return "未通過辨識"
        case .timeout: return "辨識逾時"
        case .error: return "辨識服務異常"
        case .stopped: return ""
        }
    }

    private var glyphName: String {
        switch event.phase {
        case .candidate: return "checkmark"
        case .rejected, .timeout: return "xmark"
        case .error: return "exclamationmark.triangle.fill"
        default: return "faceid"
        }
    }

    var body: some View {
        let reduce = IslandMotion.reduceMotion
        if expanded {
            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(accentColor.opacity(0.22), lineWidth: 3.5)
                        .frame(width: 66, height: 66)

                    if event.phase == .enrolling, let p = event.progress {
                        Circle()
                            .trim(from: 0, to: CGFloat(min(1, max(0.04, p))))
                            .stroke(accentColor, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: 66, height: 66)
                            .animation(IslandMotion.content, value: p)
                    } else if event.phase == .preparing || event.phase == .scanning {
                        Circle()
                            .trim(from: 0.05, to: 0.36)
                            .stroke(
                                AngularGradient(
                                    gradient: Gradient(colors: [accentColor.opacity(0.1), accentColor]),
                                    center: .center
                                ),
                                style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                            )
                            .frame(width: 66, height: 66)
                            .rotationEffect(.degrees(spin && !reduce ? 360 : 0))
                            .animation(
                                reduce ? nil : Animation.linear(duration: 1.05).repeatForever(autoreverses: false),
                                value: spin
                            )
                    } else {
                        Circle()
                            .fill(accentColor.opacity(0.18))
                            .frame(width: 66, height: 66)
                    }

                    Image(systemName: glyphName)
                        .font(.system(size: event.phase == .candidate ? 28 : 30, weight: .semibold))
                        .foregroundColor(accentColor)
                        .scaleEffect(event.phase == .candidate ? checkScale : 1.0)
                }
                .offset(x: shakeOffset)

                VStack(spacing: 2) {
                    Text(titleText)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text("RecognizeMe")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.white.opacity(0.55))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { triggerPhaseAnimation() }
            .onChange(of: event.phase) { _ in triggerPhaseAnimation() }
        } else {
            HStack(spacing: 6) {
                Image(systemName: glyphName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(accentColor)
                Text(titleText)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.95))
                    .lineLimit(1)
                Spacer(minLength: 4)
                PrivacyDotsView(privacy: privacy, isScreenRecording: isScreenRecording)
            }
        }
    }

    private func triggerPhaseAnimation() {
        let reduce = IslandMotion.reduceMotion
        spin = (event.phase == .preparing || event.phase == .scanning) && !reduce
        if event.phase == .candidate {
            checkScale = reduce ? 1.0 : 0.45
            withAnimation(IslandMotion.micro) { checkScale = 1.0 }
        }
        if !reduce && (event.phase == .rejected || event.phase == .timeout || event.phase == .error) {
            withAnimation(.easeInOut(duration: 0.06)) { shakeOffset = -7 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) {
                withAnimation(.easeInOut(duration: 0.06)) { shakeOffset = 7 }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                withAnimation(.easeInOut(duration: 0.06)) { shakeOffset = -4 }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.21) {
                withAnimation(IslandMotion.micro) { shakeOffset = 0 }
            }
        } else {
            shakeOffset = 0
        }
    }
}

// 原生風格圓形下載進度環：
// - 有明確進度（0...1）：精確圓弧填滿並隨下載進度平滑彈簧前進；
// - 無總大小（Chrome .crdownload / Firefox .part）：流暢旋轉青色弧線；
// - 已暫停：停駐橘黃色進度環並切換為暫停圖示；
// - 已完成：滿圈綠色並切換為勾勾。
private struct DownloadProgressRing: View {
    let progress: Double?
    let isPaused: Bool
    let isCompleted: Bool
    let size: CGFloat

    @State private var spin = false

    private var accent: Color {
        if isCompleted { return .green }
        if isPaused { return .orange }
        return .cyan
    }

    private var lineWidth: CGFloat { size >= 28 ? 3.0 : 2.0 }

    var body: some View {
        let reduce = IslandMotion.reduceMotion
        ZStack {
            Circle()
                .stroke(accent.opacity(0.24), lineWidth: lineWidth)

            if isCompleted {
                Circle()
                    .stroke(accent, lineWidth: lineWidth)
            } else if let p = progress {
                Circle()
                    .trim(from: 0, to: CGFloat(min(1.0, max(0.03, p))))
                    .stroke(accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.25), value: p)
            } else if isPaused {
                Circle()
                    .trim(from: 0, to: 0.65)
                    .stroke(accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            } else {
                Circle()
                    .trim(from: 0.08, to: 0.44)
                    .stroke(accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(spin && !reduce ? 360 : 0))
                    .animation(
                        reduce ? nil : Animation.linear(duration: 1.0).repeatForever(autoreverses: false),
                        value: spin
                    )
            }

            Image(systemName: isCompleted ? "checkmark" : (isPaused ? "pause.fill" : "arrow.down"))
                .font(.system(size: size >= 28 ? 12 : 7.5, weight: .bold))
                .foregroundColor(accent)
        }
        .frame(width: size, height: size)
        .onAppear {
            spin = !isPaused && !isCompleted && progress == nil && !reduce
        }
        .onChange(of: isPaused) { paused in
            spin = !paused && !isCompleted && progress == nil && !reduce
        }
        .onChange(of: isCompleted) { done in
            spin = !isPaused && !done && progress == nil && !reduce
        }
    }
}

// 下載專屬靈動島視圖：
// - 收合態：左側圓形進度環（支援精確進度、旋轉弧線、暫停橘環與完成綠環），右側僅顯示百分比／速率／「已暫停」／「完成」；
// - 點一下展開：彈出檔案圖示、完整下載檔名、進度環與狀態說明，完成後提供「在 Finder 顯示／開啟」按鈕。
private struct DownloadCapsuleView: View {
    let download: DownloadIslandModel
    let expanded: Bool
    let privacy: PrivacyState
    let isScreenRecording: Bool
    let onReveal: () -> Void
    let onOpen: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        let accent: Color = download.isCompleted ? .green : (download.isPaused ? .orange : .cyan)
        if expanded {
            let url = URL(fileURLWithPath: download.filePath)
            let fileIcon = NSWorkspace.shared.icon(forFile: download.filePath)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(nsImage: fileIcon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 34, height: 34)
                        .onDrag {
                            NSItemProvider(contentsOf: url) ?? NSItemProvider(object: url as NSURL)
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(download.fileName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(download.detailText)
                            .font(.system(size: 11))
                            .foregroundColor(accent.opacity(0.92))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    DownloadProgressRing(
                        progress: download.progress,
                        isPaused: download.isPaused,
                        isCompleted: download.isCompleted,
                        size: 30
                    )
                }

                if download.isCompleted {
                    HStack(spacing: 8) {
                        Button(action: onReveal) {
                            HStack(spacing: 4) {
                                Image(systemName: "folder.fill").font(.system(size: 10))
                                Text("在 Finder 顯示").font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.16))
                            .clipShape(Capsule())
                        }.buttonStyle(.plain)

                        Button(action: onOpen) {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up.right.square").font(.system(size: 10))
                                Text("開啟").font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundColor(.black)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.green.opacity(0.92))
                            .clipShape(Capsule())
                        }.buttonStyle(.plain)

                        Spacer(minLength: 0)

                        Button(action: onDismiss) {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.white.opacity(0.65))
                                .padding(6)
                                .background(Color.white.opacity(0.12))
                                .clipShape(Circle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        } else {
            HStack(spacing: 0) {
                DownloadProgressRing(
                    progress: download.progress,
                    isPaused: download.isPaused,
                    isCompleted: download.isCompleted,
                    size: 15
                )
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Text(download.compactStatus)
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundColor(accent)
                        .lineLimit(1)
                    PrivacyDotsView(privacy: privacy, isScreenRecording: isScreenRecording)
                }
            }
        }
    }
}

// 剪貼簿歷史展開面板（點擊項目直接回寫剪貼簿，支援釘選置頂、單筆刪除，自動略過密碼管理器標記內容）。
private struct ClipboardHistoryView: View {
    let entries: [ClipboardEntry]
    let onCopy: (ClipboardEntry) -> Void
    let onOpenURL: (ClipboardEntry) -> Void
    let onTogglePin: (String) -> Void
    let onRemove: (String) -> Void
    let onClear: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "doc.on.clipboard.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.indigo)
                Text("剪貼簿歷史（\(entries.count)）")
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                if !entries.isEmpty {
                    Button(action: onClear) {
                        Text(entries.contains(where: \.isPinned) && entries.contains(where: { !$0.isPinned }) ? "清未釘選" : "清除")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(.white.opacity(0.75))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.14))
                            .clipShape(Capsule())
                    }.buttonStyle(.plain)
                }
            }

            if entries.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "clipboard")
                        .font(.system(size: 18))
                        .foregroundColor(.white.opacity(0.5))
                    Text("複製文字或連結後將自動暫存於此（不記錄密碼）")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.65))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 5) {
                        ForEach(entries.prefix(6)) { entry in
                            HStack(spacing: 6) {
                                Button(action: { onCopy(entry) }) {
                                    HStack(spacing: 7) {
                                        Image(systemName: entry.isPinned ? "pin.fill" : (entry.isURL ? "link" : "text.alignleft"))
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundColor(entry.isPinned ? .yellow : (entry.isURL ? .cyan : .white.opacity(0.7)))
                                            .frame(width: 14)
                                        Text(entry.preview)
                                            .font(.system(size: 11.5))
                                            .foregroundColor(.white.opacity(0.92))
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        Spacer(minLength: 0)
                                    }
                                }
                                .buttonStyle(.plain)

                                if entry.isURL {
                                    Button(action: { onOpenURL(entry) }) {
                                        Image(systemName: "arrow.up.right.square")
                                            .font(.system(size: 9.5))
                                            .foregroundColor(.cyan.opacity(0.85))
                                    }.buttonStyle(.plain)
                                }

                                Button(action: { onTogglePin(entry.id) }) {
                                    Image(systemName: entry.isPinned ? "pin.slash" : "pin")
                                        .font(.system(size: 9.5))
                                        .foregroundColor(entry.isPinned ? .yellow : .white.opacity(0.45))
                                }.buttonStyle(.plain)

                                Button(action: { onRemove(entry.id) }) {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9))
                                        .foregroundColor(.white.opacity(0.4))
                                }.buttonStyle(.plain)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(entry.isPinned ? Color.yellow.opacity(0.11) : Color.white.opacity(0.09))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
            }
        }
    }
}

// macOS 12 Monterey 專屬透明深色 NSTextView 包裝，支援流暢中文輸入法與深色玻璃質感。
private struct DarkScratchpadEditor: NSViewRepresentable {
    @Binding var text: String
    let onTextChange: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder

        let tv = NSTextView()
        tv.isEditable = true
        tv.isSelectable = true
        tv.isRichText = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.font = NSFont.systemFont(ofSize: 12)
        tv.textColor = NSColor.white.withAlphaComponent(0.95)
        tv.insertionPointColor = NSColor.systemYellow
        tv.textContainerInset = NSSize(width: 4, height: 6)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.string = text
        tv.delegate = context.coordinator
        scroll.documentView = tv
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let tv = nsView.documentView as? NSTextView else { return }
        if tv.string != text {
            tv.string = text
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        let parent: DarkScratchpadEditor
        init(_ parent: DarkScratchpadEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            let val = String(tv.string.prefix(ScratchpadStore.maxLength))
            if tv.string != val { tv.string = val }
            parent.text = val
            parent.onTextChange(val)
        }
    }
}

// 靈動島快速便條展開面板（⌃⌥N 隨時記下待辦或臨時文字，內建即時四則與單位換算結果膠囊，支援一鍵複製與清空）。
private struct ScratchpadPanelView: View {
    @Binding var text: String
    let onChange: (String) -> Void
    let onCopyAll: () -> Void
    let onCopyCalc: (String) -> Void
    let onClear: () -> Void

    var body: some View {
        let calcResult = QuickExpressionEvaluator.evaluateLastLine(of: text)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "note.text")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.yellow)
                Text("快速便條")
                    .font(.system(size: 12, weight: .semibold))
                if let res = calcResult {
                    Button(action: { onCopyCalc(res.formatted) }) {
                        Text("= \(res.formatted)")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundColor(.black)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.92))
                            .clipShape(Capsule())
                    }.buttonStyle(.plain)
                } else {
                    Text("\(text.count) 字")
                        .font(.system(size: 10, design: .rounded).monospacedDigit())
                        .foregroundColor(.white.opacity(0.5))
                }
                Spacer(minLength: 0)
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button(action: onCopyAll) {
                        Text("複製")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(.yellow)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.yellow.opacity(0.18))
                            .clipShape(Capsule())
                    }.buttonStyle(.plain)

                    Button(action: onClear) {
                        Text("清空")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(.white.opacity(0.75))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.14))
                            .clipShape(Capsule())
                    }.buttonStyle(.plain)
                }
            }

            DarkScratchpadEditor(text: $text, onTextChange: onChange)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

// 即時截圖預覽膠囊（按下 ⇧⌘3 / ⇧⌘4 立即顯示縮圖，支援拖曳分享、一鍵複製圖片、AirDrop、加入托盤與移至垃圾桶）。
private struct ScreenshotCapsuleView: View {
    let shot: ScreenshotFileEntry
    let expanded: Bool
    let privacy: PrivacyState
    let isScreenRecording: Bool
    let onCopyImage: () -> Void
    let onAirDrop: () -> Void
    let onAddToShelf: () -> Void
    let onTrash: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        let url = URL(fileURLWithPath: shot.path)
        let previewImg = NSImage(contentsOfFile: shot.path)
        if expanded {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    Group {
                        if let img = previewImg {
                            Image(nsImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        } else {
                            Image(systemName: "photo")
                                .font(.system(size: 16))
                                .foregroundColor(.cyan)
                        }
                    }
                    .frame(width: 52, height: 36)
                    .background(Color.white.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .onDrag {
                        NSItemProvider(contentsOf: url) ?? NSItemProvider(object: url as NSURL)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(shot.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("新截圖 · \(ByteRateFormatter.formatBytes(shot.sizeBytes)) · 可拖曳分享")
                            .font(.system(size: 10.5))
                            .foregroundColor(.cyan.opacity(0.9))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white.opacity(0.65))
                            .padding(6)
                            .background(Color.white.opacity(0.12))
                            .clipShape(Circle())
                    }.buttonStyle(.plain)
                }

                HStack(spacing: 6) {
                    actionChip(icon: "doc.on.doc.fill", title: "複製圖片", fg: .black, bg: .cyan.opacity(0.92), action: onCopyImage)
                    actionChip(icon: "paperplane.fill", title: "AirDrop", fg: .white, bg: .white.opacity(0.16), action: onAirDrop)
                    actionChip(icon: "tray.and.arrow.down.fill", title: "托盤", fg: .white, bg: .white.opacity(0.16), action: onAddToShelf)
                    Spacer(minLength: 0)
                    actionChip(icon: "trash.fill", title: "刪除", fg: .red, bg: .red.opacity(0.18), action: onTrash)
                }
            }
        } else {
            HStack(spacing: 0) {
                if let img = previewImg {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 20, height: 14)
                        .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                } else {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.cyan)
                }
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Text("新截圖")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.cyan)
                        .lineLimit(1)
                    PrivacyDotsView(privacy: privacy, isScreenRecording: isScreenRecording)
                }
            }
        }
    }

    private func actionChip(icon: String, title: String, fg: Color, bg: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3.5) {
                Image(systemName: icon).font(.system(size: 9.5, weight: .semibold))
                Text(title).font(.system(size: 10.5, weight: .semibold))
            }
            .foregroundColor(fg)
            .padding(.horizontal, 8.5)
            .padding(.vertical, 4)
            .background(bg)
            .clipShape(Capsule())
        }.buttonStyle(.plain)
    }
}

// 行事曆會議倒數與一鍵加入視圖（收合顯示精簡倒數，點一下展開顯示完整會議標題與加入／開啟按鈕）。
private struct MeetingCapsuleView: View {
    let meeting: UpcomingMeeting
    let compactStatus: String
    let detailText: String
    let expanded: Bool
    let privacy: PrivacyState
    let isScreenRecording: Bool
    let onJoin: () -> Void
    let onOpenCalendar: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        let isOngoing = compactStatus == "進行中"
        let accent: Color = isOngoing ? .green : .purple
        if expanded {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(accent.opacity(0.22))
                            .frame(width: 34, height: 34)
                        Image(systemName: meeting.meetingURL != nil ? "video.fill" : "calendar")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(accent)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(meeting.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(detailText)
                            .font(.system(size: 11))
                            .foregroundColor(accent.opacity(0.92))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    if meeting.meetingURL != nil {
                        Button(action: onJoin) {
                            HStack(spacing: 4) {
                                Image(systemName: "video.fill").font(.system(size: 10))
                                Text("加入會議").font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundColor(.black)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 4)
                            .background(Color.green.opacity(0.92))
                            .clipShape(Capsule())
                        }.buttonStyle(.plain)
                    }
                    Button(action: onOpenCalendar) {
                        HStack(spacing: 4) {
                            Image(systemName: "calendar").font(.system(size: 10))
                            Text("開啟行事曆").font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.16))
                        .clipShape(Capsule())
                    }.buttonStyle(.plain)
                    Spacer(minLength: 0)
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white.opacity(0.65))
                            .padding(6)
                            .background(Color.white.opacity(0.12))
                            .clipShape(Circle())
                    }.buttonStyle(.plain)
                }
            }
        } else {
            HStack(spacing: 0) {
                Image(systemName: meeting.meetingURL != nil ? "video.fill" : "calendar")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(accent)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Text(compactStatus)
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundColor(accent)
                        .lineLimit(1)
                    PrivacyDotsView(privacy: privacy, isScreenRecording: isScreenRecording)
                }
            }
        }
    }
}

// CoreAudio 音訊輸出裝置切換、即時輸出音量滑桿與一鍵麥克風靜音展開面板。
private struct AudioOutputPickerView: View {
    let devices: [AudioOutputDeviceItem]
    let outputVolume: Double
    let outputMuted: Bool
    let micState: InputMicMuteState?
    let onSelect: (UInt32) -> Void
    let onSetVolume: (Double) -> Void
    let onToggleOutputMute: () -> Void
    let onToggleMicMute: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "airplayaudio")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.cyan)
                Text("音訊輸出")
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                if let mic = micState, mic.canMute {
                    Button(action: onToggleMicMute) {
                        HStack(spacing: 4) {
                            Image(systemName: mic.isMuted ? "mic.slash.fill" : "mic.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(mic.isMuted ? "麥克風已靜音" : "靜音麥克風")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundColor(mic.isMuted ? .white : .orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(mic.isMuted ? Color.red.opacity(0.82) : Color.orange.opacity(0.18))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            // 系統即時音量滑桿與一鍵靜音
            HStack(spacing: 8) {
                Button(action: onToggleOutputMute) {
                    Image(systemName: outputMuted || outputVolume <= 0.005 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(outputMuted ? .orange : .white.opacity(0.85))
                        .frame(width: 16)
                }.buttonStyle(.plain)

                Slider(
                    value: Binding(
                        get: { outputMuted ? 0 : outputVolume },
                        set: { onSetVolume($0) }
                    ),
                    in: 0...1
                )
                .controlSize(.mini)

                Text("\(Int(((outputMuted ? 0 : outputVolume) * 100).rounded()))%")
                    .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundColor(.white.opacity(0.75))
                    .frame(width: 30, alignment: .trailing)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            if devices.isEmpty {
                Text("目前找不到可用音訊輸出裝置")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.65))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 5) {
                        ForEach(devices.prefix(5)) { dev in
                            Button(action: { onSelect(dev.id) }) {
                                HStack(spacing: 8) {
                                    Image(systemName: dev.transport.symbolName)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(dev.isDefault ? .green : .white.opacity(0.75))
                                        .frame(width: 16)
                                    Text(dev.name)
                                        .font(.system(size: 11.5, weight: dev.isDefault ? .semibold : .regular))
                                        .foregroundColor(.white.opacity(dev.isDefault ? 0.98 : 0.85))
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    Spacer(minLength: 0)
                                    if dev.isDefault {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 12))
                                            .foregroundColor(.green)
                                    }
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(dev.isDefault ? Color.green.opacity(0.16) : Color.white.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}

// 閒置展開時的桌面微儀表板（顯示 CPU／RAM／GPU／CPU 溫度／網路速度／電量，下方為四顆經典方塊快捷鈕）。
private struct IdleDashboardView: View {
    let batteryPercent: Int?
    let batteryAC: Bool
    let batteryTimeText: String?
    let perf: SystemPerfSnapshot
    let netSpeed: NetworkSpeedSnapshot
    let keepAwakeActive: Bool
    let keepAwakeRemaining: String?
    let shelfCount: Int
    let clipboardCount: Int
    let onPomodoro: () -> Void
    let onShelf: () -> Void
    let onClipboard: () -> Void
    let onKeepAwake: () -> Void

    private var tempColor: Color {
        guard let t = perf.cpuTempCelsius else { return .white.opacity(0.6) }
        if t >= 85 { return .red }
        if t >= 68 { return .orange }
        return .green
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 第一列：CPU / RAM / GPU / CPU 溫度
            HStack(spacing: 10) {
                HStack(spacing: 3) {
                    Image(systemName: "cpu")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.cyan)
                    Text("CPU \(perf.cpuPercent)%")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                }
                HStack(spacing: 3) {
                    Image(systemName: "memorychip")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.purple)
                    Text("RAM \(perf.memoryPercent)%")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                }
                if let gpu = perf.gpuPercent {
                    HStack(spacing: 3) {
                        Image(systemName: "cube.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(.mint)
                        Text("GPU \(gpu)%")
                            .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                    }
                }
                Spacer(minLength: 0)
                if let temp = perf.cpuTempCelsius {
                    HStack(spacing: 2.5) {
                        Image(systemName: "thermometer")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(tempColor)
                        Text("\(Int(temp.rounded()))°C")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundColor(tempColor)
                    }
                }
            }
            .foregroundColor(.white.opacity(0.9))

            // 第二列：即時網路上下行速度 / 電量
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Text("↓ \(netSpeed.formattedDown)")
                        .foregroundColor(.cyan.opacity(0.92))
                    Text("↑ \(netSpeed.formattedUp)")
                        .foregroundColor(.green.opacity(0.9))
                }
                .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                .lineLimit(1)
                Spacer(minLength: 0)
                if let pct = batteryPercent {
                    HStack(spacing: 3.5) {
                        Image(systemName: batteryAC ? "bolt.fill" : "battery.75")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(batteryAC ? .green : (pct <= 20 ? .orange : .white.opacity(0.85)))
                        Text(batteryTimeText.map { "\(pct)% · \($0)" } ?? "\(pct)%")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                            .lineLimit(1)
                    }
                }
            }
            .foregroundColor(.white.opacity(0.88))

            // 下方四個方塊：番茄鐘 / 托盤 / 剪貼簿 / 防休眠
            HStack(spacing: 8) {
                quickPill(icon: "timer", title: "番茄鐘", active: false, tint: .orange, action: onPomodoro)
                quickPill(icon: "tray.full.fill", title: shelfCount > 0 ? "托盤 \(shelfCount)" : "托盤", active: shelfCount > 0, tint: .cyan, action: onShelf)
                quickPill(icon: "doc.on.clipboard", title: clipboardCount > 0 ? "剪貼 \(clipboardCount)" : "剪貼簿", active: false, tint: .indigo, action: onClipboard)
                quickPill(
                    icon: "cup.and.saucer.fill",
                    title: keepAwakeActive ? (keepAwakeRemaining ?? "防休眠") : "防休眠",
                    active: keepAwakeActive,
                    tint: .yellow,
                    action: onKeepAwake
                )
            }
        }
    }

    private func quickPill(icon: String, title: String, active: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(active ? .black : tint)
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(active ? .black : .white.opacity(0.88))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(active ? tint : Color.white.opacity(0.11))
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// 檔案暫存托盤展開視圖（支援拖放加入、二次拖出至其他 App、一鍵 AirDrop 分享、在 Finder 顯示與清除）。
struct FileShelfExpandedView: View {
    let items: [ShelfItem]
    let isDragHovered: Bool
    let onRemove: (String) -> Void
    let onClear: () -> Void
    let onAirDrop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(isDragHovered ? .cyan : .white.opacity(0.85))
                Text(isDragHovered ? "放開以加入暫存托盤" : "檔案暫存托盤（\(items.count)）")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if !items.isEmpty {
                    Button(action: onAirDrop) {
                        HStack(spacing: 3) {
                            Image(systemName: "paperplane.fill").font(.system(size: 9))
                            Text("AirDrop").font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundColor(.cyan)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color.cyan.opacity(0.18))
                        .clipShape(Capsule())
                    }.buttonStyle(.plain)

                    Button(action: onClear) {
                        Text("清除")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white.opacity(0.75))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.14))
                            .clipShape(Capsule())
                    }.buttonStyle(.plain)
                }
            }

            if items.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "arrow.down.doc")
                        .font(.system(size: 20))
                        .foregroundColor(isDragHovered ? .cyan : .white.opacity(0.55))
                    Text("從 Finder 拖曳檔案到膠囊即可暫存，並可隨時拖出")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.65))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            isDragHovered ? Color.cyan.opacity(0.85) : Color.white.opacity(0.2),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                        )
                )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(items) { item in
                            ShelfCardView(item: item, onRemove: { onRemove(item.id) })
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }
}

private struct ShelfCardView: View {
    let item: ShelfItem
    let onRemove: () -> Void

    var body: some View {
        let url = URL(fileURLWithPath: item.path)
        let icon = NSWorkspace.shared.icon(forFile: item.path)
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 4) {
                Image(nsImage: icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 34, height: 34)
                Text(item.name)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.white.opacity(0.9))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(width: 66)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .onTapGesture {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            .onDrag {
                NSItemProvider(contentsOf: url) ?? NSItemProvider(object: url as NSURL)
            }
            .contextMenu {
                Button("透過 AirDrop 分享") {
                    if let svc = NSSharingService(named: .sendViaAirDrop) {
                        NSApp.activate(ignoringOtherApps: true)
                        svc.perform(withItems: [url])
                    }
                }
                Button("在 Finder 中顯示") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                Button("拷貝檔案路徑") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.path, forType: .string)
                }
                Divider()
                Button("從暫存托盤移除", action: onRemove)
            }

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.7))
            }
            .buttonStyle(.plain)
            .offset(x: 3, y: -3)
        }
    }
}

struct IslandView: View {
    @ObservedObject var model: IslandViewModel
    @State private var ringPulse = false
    @State private var pressScale: CGFloat = 1.0

    private var activity: Activity? { model.activities.first }
    private var secondaryCount: Int { max(0, model.activities.count - 1) }
    private var attached: Bool { model.notchWidth != nil && !model.insideNotch }

    private var isSplitMusicTimer: Bool {
        model.faceEvent == nil && model.downloadState == nil && model.activeScreenshot == nil && !model.showClipboard && !model.showAudioOutputs && !model.showScratchpad && activity == nil && !model.showShelf && !model.isDragHovered && model.nowPlaying != nil && model.timerState != nil
    }

    private var spokenDetail: String {
        if model.showShelf || model.isDragHovered {
            return "檔案暫存托盤，共 \(model.shelfItems.count) 個檔案"
        }
        if let item = activity {
            var parts: [String] = []
            if let p = item.progress { parts.append("\(Int(p * 100))%") }
            if model.expanded {
                if !item.detail.isEmpty { parts.append(item.detail) }
                parts += model.activities.dropFirst().prefix(2).map(\.title)
            } else if secondaryCount > 0 { parts.append("另有 \(secondaryCount) 項活動") }
            return parts.joined(separator: "，")
        }
        if isSplitMusicTimer, let np = model.nowPlaying, let t = model.timerState {
            return "\(np.title)，以及\(t.label) \(model.timerText)"
        }
        if let t = model.timerState {
            let state = t.isPaused ? "已暫停" : "倒數中"
            return "\(t.label) \(model.timerText)，\(state)"
        }
        if let np = model.nowPlaying {
            let state = np.isPlaying ? "播放中" : "已暫停"
            return np.artist.isEmpty ? "\(np.title)，\(state)" : "\(np.title) · \(np.artist)，\(state)"
        }
        if model.privacy.anyActive || model.isScreenRecording {
            var active: [String] = []
            if model.isScreenRecording { active.append("螢幕錄製中") }
            if model.privacy.cameraActive { active.append("攝影機使用中") }
            if model.privacy.microphoneActive { active.append("麥克風使用中") }
            return active.joined(separator: "，")
        }
        return "目前沒有活動"
    }

    private func symbol(for item: Activity) -> String {
        switch item.id {
        case "brightness": return "sun.max.fill"
        case "wifi": return item.title.contains("已斷線") || item.title.contains("關閉") ? "wifi.slash" : "wifi"
        case "focus": return item.title.contains("關閉") ? "moon" : "moon.fill"
        case "unlock": return "lock.open.fill"
        case "screen-rec": return "record.circle.fill"
        case "download": return "arrow.down.circle.fill"
        case "download-done": return "checkmark.circle.fill"
        case "volume-mount": return "externaldrive.fill.badge.plus"
        case "volume-unmount": return "eject.fill"
        case "mirroring": return "airplayvideo"
        case "hotspot": return "personalhotspot"
        case "keep-awake": return "cup.and.saucer.fill"
        case "clipboard-copied": return "doc.on.clipboard.fill"
        case "audio-output": return "airplayaudio"
        case "mic-mute": return item.title.contains("已靜音") ? "mic.slash.fill" : "mic.fill"
        case "input-source": return "globe"
        case "caps-lock": return item.title.contains("開啟") ? "capslock.fill" : "capslock"
        case "disk-low": return "externaldrive.badge.exclamationmark"
        case "screenshot-trash": return "trash.fill"
        case "audio-vol": return "speaker.wave.2.fill"
        case "audio-mute": return item.title.contains("已靜音") ? "speaker.slash.fill" : "speaker.wave.2.fill"
        case "bt-audio": return "headphones"
        case "battery", "battery-charge", "battery-low":
            return item.title.contains("充電") || item.title.contains("電源") ? "bolt.fill" : "battery.25"
        default:
            return symbol(for: item.kind)
        }
    }

    private func symbol(for kind: ActivityKind?) -> String {
        switch kind {
        case .face: return "faceid"
        case .research: return "waveform.path.ecg"
        case .agent: return "terminal"
        case .music: return "music.note"
        case .battery: return "battery.75"
        case .system: return model.isAlarmRinging ? "bell.and.waves.left.and.right.fill" : "bell"
        case nil: return "circle.fill"
        }
    }

    private func accentColor(for item: Activity) -> Color {
        if model.isAlarmRinging { return .orange }
        switch item.id {
        case "brightness": return .yellow
        case "wifi": return item.title.contains("已斷線") || item.title.contains("關閉") ? .orange : .cyan
        case "focus": return item.title.contains("關閉") ? .white.opacity(0.75) : .purple
        case "unlock": return .green
        case "screen-rec": return .red
        case "download": return .cyan
        case "download-done": return .green
        case "volume-mount": return .green
        case "volume-unmount": return .orange
        case "mirroring": return .blue
        case "hotspot": return .green
        case "keep-awake": return .yellow
        case "clipboard-copied": return .green
        case "audio-output": return .cyan
        case "mic-mute": return item.title.contains("已靜音") ? .red : .green
        case "input-source": return .cyan
        case "caps-lock": return item.title.contains("開啟") ? .yellow : .white.opacity(0.75)
        case "disk-low": return .orange
        case "screenshot-trash": return .orange
        case "audio-mute": return item.title.contains("已靜音") ? .orange : .white.opacity(0.9)
        case "bt-audio": return .cyan
        case "battery", "battery-charge", "battery-low":
            if item.title.contains("充電") || item.title.contains("電源") { return .green }
            if let p = item.progress, p <= 0.10 { return .red }
            if let p = item.progress, p <= 0.20 { return .orange }
            return .white.opacity(0.9)
        default:
            return .white.opacity(0.92)
        }
    }

    private func musicAccentColor(_ np: NowPlayingState) -> Color {
        guard let rgb = np.accentRGB else { return .white }
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }

    @ViewBuilder
    private func artworkThumb(_ data: Data?, size: CGFloat) -> some View {
        if let data = data, let img = NSImage(data: data) {
            Image(nsImage: img)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size > 20 ? 8 : 4, style: .continuous))
        } else {
            Image(systemName: "music.note")
                .font(.system(size: size > 20 ? 18 : 11, weight: .semibold))
                .foregroundColor(.white.opacity(0.9))
                .frame(width: size, height: size)
                .background(Color.white.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: size > 20 ? 8 : 4, style: .continuous))
        }
    }

    @ViewBuilder
    private func activityContent(_ item: Activity) -> some View {
        let accent = accentColor(for: item)
        HStack(spacing: 9) {
            Image(systemName: symbol(for: item))
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(accent)
                .rotationEffect(.degrees(model.isAlarmRinging && ringPulse ? 12 : (model.isAlarmRinging ? -12 : 0)))
                .animation(
                    model.isAlarmRinging && !IslandMotion.reduceMotion
                        ? Animation.easeInOut(duration: 0.14).repeatForever(autoreverses: true)
                        : .default,
                    value: ringPulse
                )
            Text(item.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 0)
            if secondaryCount > 0 { Text("+\(secondaryCount)").font(.system(size: 10, weight: .medium)).foregroundColor(.white.opacity(0.7)) }
            if let p = item.progress {
                Text("\(Int(p * 100))%")
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundColor(accent)
            }
            PrivacyDotsView(privacy: model.privacy, isScreenRecording: model.isScreenRecording)
        }
        if model.expanded {
            Text(item.detail.isEmpty ? "活動進行中" : item.detail).font(.system(size: 11)).foregroundColor(.white.opacity(0.75)).lineLimit(2)
            if item.id == "timer-done" && item.title == "番茄鐘完成" {
                Button(action: model.onStartPomodoroBreak) {
                    HStack(spacing: 4) {
                        Image(systemName: "cup.and.saucer.fill").font(.system(size: 10))
                        Text("開始 5 分鐘短休").font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.92))
                    .clipShape(Capsule())
                }.buttonStyle(.plain)
            }
            if let p = item.progress {
                ProgressView(value: p)
                    .progressViewStyle(LinearProgressViewStyle(tint: accent))
                    .scaleEffect(x: 1, y: 0.8, anchor: .center)
            }
            ForEach(Array(model.activities.dropFirst().prefix(2)), id: \.id) { secondary in
                HStack(spacing: 6) {
                    Image(systemName: symbol(for: secondary.kind)).font(.system(size: 10))
                    Text(secondary.title).font(.system(size: 11)).lineLimit(1)
                    Spacer(minLength: 0)
                }.foregroundColor(.white.opacity(0.65))
            }
        }
    }

    @ViewBuilder
    private func nowPlayingExpanded(_ np: NowPlayingState, compactHeight: Bool = false) -> some View {
        let tint = musicAccentColor(np)
        VStack(alignment: .leading, spacing: compactHeight ? 6 : 8) {
            HStack(spacing: 12) {
                artworkThumb(np.artworkData, size: compactHeight ? 32 : 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(np.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if !np.artist.isEmpty {
                        Text(np.artist).font(.system(size: 11)).foregroundColor(.white.opacity(0.68)).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                WaveformView(active: np.isPlaying, tint: tint)
                PrivacyDotsView(privacy: model.privacy, isScreenRecording: model.isScreenRecording)
            }
            if !compactHeight, let p = np.progress {
                MusicScrubBar(
                    progress: p,
                    elapsed: np.elapsed,
                    duration: np.duration,
                    accent: tint,
                    onSeek: model.onSeek
                )
            }
            HStack(spacing: 28) {
                Button(action: model.onToggleAudioOutputs) {
                    Image(systemName: "airplayaudio")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.75))
                }.buttonStyle(.plain)
                Spacer(minLength: 0)
                Button(action: model.onPrevious) {
                    Image(systemName: "backward.fill").font(.system(size: 14))
                }.buttonStyle(.plain)
                Button(action: model.onPlayPause) {
                    Image(systemName: np.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 17))
                }.buttonStyle(.plain)
                Button(action: model.onNext) {
                    Image(systemName: "forward.fill").font(.system(size: 14))
                }.buttonStyle(.plain)
                Spacer(minLength: 0)
                Color.clear.frame(width: 14, height: 14)
            }
            .foregroundColor(.white)
        }
    }

    @ViewBuilder
    private func nowPlayingContent(_ np: NowPlayingState) -> some View {
        let tint = musicAccentColor(np)
        if model.expanded {
            nowPlayingExpanded(np)
        } else {
            HStack(spacing: 0) {
                artworkThumb(np.artworkData, size: 15)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    WaveformView(active: np.isPlaying, tint: tint)
                    PrivacyDotsView(privacy: model.privacy, isScreenRecording: model.isScreenRecording)
                }
            }
        }
    }

    @ViewBuilder
    private func timerRowExpanded(_ timer: IslandTimer, compact: Bool = false) -> some View {
        let accent = Color.orange
        let btnSize: CGFloat = compact ? 28 : 38
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Button(action: model.onTimerTogglePause) {
                    ZStack {
                        Circle().fill(accent.opacity(0.24)).frame(width: btnSize, height: btnSize)
                        Image(systemName: timer.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: compact ? 12 : 16, weight: .semibold))
                            .foregroundColor(accent)
                    }
                }.buttonStyle(.plain)
                Button(action: model.onTimerCancel) {
                    ZStack {
                        Circle().fill(Color.white.opacity(0.18)).frame(width: btnSize, height: btnSize)
                        Image(systemName: "xmark")
                            .font(.system(size: compact ? 11 : 15, weight: .semibold))
                            .foregroundColor(.white)
                    }
                }.buttonStyle(.plain)
                if !compact {
                    Button(action: model.onTimerExtendMinute) {
                        Text("+1分")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundColor(accent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(accent.opacity(0.18))
                            .clipShape(Capsule())
                    }.buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 1) {
                Text(timer.isPaused ? "\(timer.label) · 已暫停" : timer.label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(accent.opacity(0.85))
                Text(model.timerText)
                    .font(.system(size: compact ? 19 : 26, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundColor(accent)
            }
        }
    }

    @ViewBuilder
    private func timerContent(_ timer: IslandTimer) -> some View {
        let accent = Color.orange
        if model.expanded {
            timerRowExpanded(timer)
        } else {
            HStack(spacing: 0) {
                Image(systemName: timer.isPaused ? "pause.circle.fill" : "timer")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(accent)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Text(model.timerText)
                        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundColor(accent)
                    PrivacyDotsView(privacy: model.privacy, isScreenRecording: model.isScreenRecording)
                }
            }
        }
    }

    // 雙活動分離氣泡（對照 iPhone 0:52）：左側音樂膠囊＋6 pt 透明間距＋右側彈簧彈出的橘色計時氣泡。
    @ViewBuilder
    private func splitCompactView(np: NowPlayingState, timer: IslandTimer, fillColor: Color) -> some View {
        HStack(spacing: 6) {
            ZStack {
                Capsule(style: .continuous).fill(fillColor)
                HStack(spacing: 0) {
                    artworkThumb(np.artworkData, size: 15)
                    Spacer(minLength: 6)
                    WaveformView(active: np.isPlaying, tint: musicAccentColor(np))
                }
                .padding(.horizontal, 7)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            ZStack {
                Circle().fill(fillColor)
                Image(systemName: timer.isPaused ? "pause.fill" : "timer")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.orange)
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxHeight: .infinity)
            .transition(.scale(scale: 0.4).combined(with: .opacity))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture(perform: handleTap)
    }

    @ViewBuilder
    private var idleContent: some View {
        if model.expanded && model.showIdleDashboard {
            IdleDashboardView(
                batteryPercent: model.batteryPercent,
                batteryAC: model.batteryAC,
                batteryTimeText: model.batteryTimeText,
                perf: model.perf,
                netSpeed: model.networkSpeed,
                keepAwakeActive: model.keepAwakeActive,
                keepAwakeRemaining: model.keepAwakeRemaining,
                shelfCount: model.shelfItems.count,
                clipboardCount: model.clipboardEntries.count,
                onPomodoro: model.onQuickStartPomodoro,
                onShelf: model.onQuickToggleShelf,
                onClipboard: model.onQuickToggleClipboard,
                onKeepAwake: model.onQuickToggleKeepAwake
            )
        } else if !model.expanded && !model.shelfItems.isEmpty {
            HStack(spacing: 0) {
                Image(systemName: "tray.full.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.cyan)
                Spacer(minLength: 6)
                Text("\(model.shelfItems.count) 個檔案")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.9))
                PrivacyDotsView(privacy: model.privacy, isScreenRecording: model.isScreenRecording)
            }
        } else {
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                if model.keepAwakeActive {
                    Image(systemName: "cup.and.saucer.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.yellow)
                } else if !model.insideNotch && !model.privacy.anyActive && !model.isScreenRecording {
                    Circle().fill(Color.white.opacity(0.24)).frame(width: 6, height: 6)
                }
                if model.expanded { Text("LegacyIsland").font(.system(size: 12, weight: .medium)) }
                PrivacyDotsView(privacy: model.privacy, isScreenRecording: model.isScreenRecording)
                Spacer(minLength: 0)
            }
            if model.expanded {
                Text((model.privacy.anyActive || model.isScreenRecording) ? spokenDetail : "目前沒有活動 · 可直接拖曳檔案至此")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }

    @ViewBuilder
    private var mainStackContent: some View {
        if model.isLockScreen {
            LockScreenCapsuleView(
                faceEvent: model.faceEvent,
                timerState: model.timerState,
                timerText: model.timerText,
                nowPlaying: model.nowPlaying,
                privacy: model.privacy,
                isScreenRecording: model.isScreenRecording
            )
            .id("lockscreen-\(model.faceEvent?.phase.rawValue ?? "idle")")
            .transition(.liveActivityMorph)
        } else if let face = model.faceEvent, face.phase != .stopped {
            FaceIDWidgetView(
                event: face,
                expanded: model.expanded,
                privacy: model.privacy,
                isScreenRecording: model.isScreenRecording
            )
            .id("face-\(model.expanded)")
            .transition(.liveActivityMorph)
        } else if let dl = model.downloadState {
            DownloadCapsuleView(
                download: dl,
                expanded: model.expanded,
                privacy: model.privacy,
                isScreenRecording: model.isScreenRecording,
                onReveal: model.onRevealDownload,
                onOpen: model.onOpenDownload,
                onDismiss: model.onDismissDownload
            )
            .id("dl-\(model.expanded)")
            .transition(.liveActivityMorph)
        } else if let shot = model.activeScreenshot {
            ScreenshotCapsuleView(
                shot: shot,
                expanded: model.expanded,
                privacy: model.privacy,
                isScreenRecording: model.isScreenRecording,
                onCopyImage: model.onCopyScreenshot,
                onAirDrop: model.onAirDropScreenshot,
                onAddToShelf: model.onAddScreenshotToShelf,
                onTrash: model.onTrashScreenshot,
                onDismiss: model.onDismissScreenshot
            )
            .id("shot-\(model.expanded)")
            .transition(.liveActivityMorph)
        } else if model.showScratchpad {
            ScratchpadPanelView(
                text: Binding(
                    get: { model.scratchpadText },
                    set: { model.scratchpadText = $0 }
                ),
                onChange: model.onScratchpadChanged,
                onCopyAll: model.onCopyScratchpad,
                onCopyCalc: model.onCopyCalcResult,
                onClear: model.onClearScratchpad
            )
            .transition(.liveActivityMorph)
        } else if model.showAudioOutputs {
            AudioOutputPickerView(
                devices: model.audioOutputs,
                outputVolume: model.outputVolume,
                outputMuted: model.outputMuted,
                micState: model.micMuteState,
                onSelect: model.onSelectAudioOutput,
                onSetVolume: model.onSetOutputVolume,
                onToggleOutputMute: model.onToggleOutputMute,
                onToggleMicMute: model.onToggleMicMute
            )
            .transition(.liveActivityMorph)
        } else if model.showClipboard {
            ClipboardHistoryView(
                entries: model.clipboardEntries,
                onCopy: model.onCopyClipboardEntry,
                onOpenURL: model.onOpenClipboardURL,
                onTogglePin: model.onToggleClipboardPin,
                onRemove: model.onRemoveClipboardEntry,
                onClear: model.onClearClipboard
            )
            .transition(.liveActivityMorph)
        } else if model.showShelf || model.isDragHovered {
            FileShelfExpandedView(
                items: model.shelfItems,
                isDragHovered: model.isDragHovered,
                onRemove: model.onRemoveShelfItem,
                onClear: model.onClearShelf,
                onAirDrop: model.onAirDropShelf
            )
            .transition(.liveActivityMorph)
        } else if let item = activity {
            activityContent(item)
                .id("act-\(item.id)-\(model.expanded)")
                .transition(.liveActivityMorph)
        } else if model.expanded && isSplitMusicTimer, let np = model.nowPlaying, let timer = model.timerState {
            VStack(alignment: .leading, spacing: 8) {
                nowPlayingExpanded(np, compactHeight: true)
                Divider().background(Color.white.opacity(0.18))
                timerRowExpanded(timer, compact: true)
            }
            .transition(.liveActivityMorph)
        } else if let timer = model.timerState {
            timerContent(timer)
                .id("timer-\(model.expanded)")
                .transition(.liveActivityMorph)
        } else if let np = model.nowPlaying {
            nowPlayingContent(np)
                .id("np-\(model.expanded)")
                .transition(.liveActivityMorph)
        } else if let meeting = model.upcomingMeeting {
            MeetingCapsuleView(
                meeting: meeting,
                compactStatus: model.meetingCompactStatus,
                detailText: model.meetingDetailText,
                expanded: model.expanded,
                privacy: model.privacy,
                isScreenRecording: model.isScreenRecording,
                onJoin: model.onJoinMeeting,
                onOpenCalendar: model.onOpenCalendarApp,
                onDismiss: model.onDismissMeeting
            )
            .id("meet-\(model.expanded)")
            .transition(.liveActivityMorph)
        } else {
            idleContent
                .id("idle-\(model.expanded)")
                .transition(.liveActivityMorph)
        }
    }

    @ViewBuilder
    private func cardView(shape: IslandShape, fillColor: Color) -> some View {
        let isCompactPill = !model.expanded && model.faceEvent == nil && activity == nil && (model.downloadState != nil || model.activeScreenshot != nil || model.nowPlaying != nil || model.timerState != nil || model.upcomingMeeting != nil || !model.shelfItems.isEmpty)
        let baseHPad: CGFloat = model.expanded ? 18 : (isCompactPill ? 8 : 12)
        let hPad: CGFloat = baseHPad + (attached && model.expanded ? IslandPlacement.flareWidth : 0)
        ZStack {
            shape.fill(fillColor)
            if model.isDragHovered {
                shape.stroke(Color.cyan.opacity(0.75), lineWidth: 1.5)
            } else if model.isAlarmRinging {
                shape.stroke(Color.orange.opacity(ringPulse ? 0.85 : 0.25), lineWidth: 1.5)
            }
            VStack(alignment: .leading, spacing: 8) {
                mainStackContent
            }
            .padding(.horizontal, hPad)
            .padding(.vertical, model.expanded ? 14 : 0)
            .padding(.top, attached ? IslandPlacement.neckHeight : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(shape)
        .contentShape(shape)
        .onTapGesture(perform: handleTap)
    }

    private func handleTap() {
        if !IslandMotion.reduceMotion {
            withAnimation(IslandMotion.micro) { pressScale = 0.96 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
                withAnimation(IslandMotion.micro) { pressScale = 1.0 }
            }
        }
        model.onToggle()
    }

    @ViewBuilder
    private var pillSurface: some View {
        let shape = IslandShape(notchWidth: model.notchWidth)
        let fillColor: Color = model.notchWidth == nil ? Color(red: 0.035, green: 0.035, blue: 0.045) : .black
        Group {
            if !model.expanded && isSplitMusicTimer, let np = model.nowPlaying, let timer = model.timerState, model.notchWidth == nil {
                splitCompactView(np: np, timer: timer, fillColor: fillColor)
            } else {
                cardView(shape: shape, fillColor: fillColor)
            }
        }
        .scaleEffect(pressScale, anchor: .top)
        .shadow(
            color: Color.black.opacity(model.expanded ? 0.42 : 0.16),
            radius: model.expanded ? 14 : 3,
            x: 0,
            y: model.expanded ? 6 : 1
        )
    }

    var body: some View {
        let a11yLabel: String = activity?.title ?? model.timerState?.label ?? model.nowPlaying?.title ?? "LegacyIsland"
        Group {
            if model.useFixedCanvas {
                // 固定透明大畫布＋頂部居中定位：讓膠囊寬高與圓角可在 60fps 彈簧過衝下自由伸縮，絕不裁切圓角。
                ZStack(alignment: .top) {
                    Color.clear
                    if model.isVisible {
                        pillSurface
                            .frame(width: model.pillSize.width, height: model.pillSize.height)
                            .padding(.top, model.topPadding)
                            .transition(.scale(scale: 0.6, anchor: .top).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .animation(IslandMotion.morph, value: model.pillSize)
                .animation(IslandMotion.morph, value: model.expanded)
                .animation(IslandMotion.morph, value: model.isVisible)
                .animation(IslandMotion.content, value: isSplitMusicTimer)
            } else {
                pillSurface
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .animation(IslandMotion.content, value: model.expanded)
            }
        }
        .foregroundColor(.white)
        .onChange(of: model.isAlarmRinging) { ringing in
            ringPulse = ringing && !IslandMotion.reduceMotion
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(a11yLabel)
        .accessibilityValue(spokenDetail)
        .accessibilityHint(model.expanded ? "收合" : "展開")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { handleTap() }
    }
}
#endif
