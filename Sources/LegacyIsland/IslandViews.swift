#if os(macOS)
import AppKit
import SwiftUI
import IslandCore

// 音樂播放動態波形（4 條高低律動音訊條）；系統啟用「減少動態效果」時維持靜態。
struct WaveformView: View {
    let active: Bool
    @State private var phase = false

    var body: some View {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        HStack(spacing: 2) {
            ForEach(0..<4, id: \.self) { idx in
                let heights: [CGFloat] = active
                    ? (phase ? [4, 11, 6, 10] : [10, 5, 12, 4])
                    : [4, 4, 4, 4]
                Capsule()
                    .fill(Color.white.opacity(active ? 0.9 : 0.45))
                    .frame(width: 2, height: heights[idx])
                    .animation(
                        active && !reduceMotion
                            ? Animation.easeInOut(duration: 0.36 + Double(idx) * 0.08).repeatForever(autoreverses: true)
                            : .default,
                        value: phase
                    )
            }
        }
        .frame(height: 12)
        .onAppear {
            if active && !reduceMotion { phase = true }
        }
        .onChange(of: active) { playing in
            phase = playing && !reduceMotion
        }
    }
}

// 檔案暫存托盤展開視圖（支援拖放加入、二次拖出至其他 App、在 Finder 顯示與清除）。
struct FileShelfExpandedView: View {
    let items: [ShelfItem]
    let isDragHovered: Bool
    let onRemove: (String) -> Void
    let onClear: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(isDragHovered ? .cyan : .white.opacity(0.85))
                Text(isDragHovered ? "放開以加入暫存托盤" : "檔案暫存托盤（\(items.count)）")
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                if !items.isEmpty {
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
    let activities: [Activity]
    private var activity: Activity? { activities.first }
    private var secondaryCount: Int { max(0, activities.count - 1) }
    let nowPlaying: NowPlayingState?
    let timerState: IslandTimer?
    let timerText: String
    let shelfItems: [ShelfItem]
    let showShelf: Bool
    let isDragHovered: Bool
    let privacy: PrivacyState
    let expanded: Bool
    var insideNotch = false
    var notchWidth: CGFloat?
    private var attached: Bool { notchWidth != nil && !insideNotch }

    let toggle: () -> Void
    let onPrevious: () -> Void
    let onPlayPause: () -> Void
    let onNext: () -> Void
    let onTimerTogglePause: () -> Void
    let onTimerCancel: () -> Void
    let onRemoveShelfItem: (String) -> Void
    let onClearShelf: () -> Void

    private var isSplitMusicTimer: Bool {
        activity == nil && !showShelf && !isDragHovered && nowPlaying != nil && timerState != nil
    }

    private var spokenDetail: String {
        if showShelf || isDragHovered {
            return "檔案暫存托盤，共 \(shelfItems.count) 個檔案"
        }
        if let item = activity {
            var parts: [String] = []
            if let p = item.progress { parts.append("\(Int(p * 100))%") }
            if expanded {
                if !item.detail.isEmpty { parts.append(item.detail) }
                parts += activities.dropFirst().prefix(2).map(\.title)
            } else if secondaryCount > 0 { parts.append("另有 \(secondaryCount) 項活動") }
            return parts.joined(separator: "，")
        }
        if isSplitMusicTimer, let np = nowPlaying, let t = timerState {
            return "\(np.title)，以及\(t.label) \(timerText)"
        }
        if let t = timerState {
            let state = t.isPaused ? "已暫停" : "倒數中"
            return "\(t.label) \(timerText)，\(state)"
        }
        if let np = nowPlaying {
            let state = np.isPlaying ? "播放中" : "已暫停"
            return np.artist.isEmpty ? "\(np.title)，\(state)" : "\(np.title) · \(np.artist)，\(state)"
        }
        if privacy.anyActive {
            var active: [String] = []
            if privacy.cameraActive { active.append("攝影機使用中") }
            if privacy.microphoneActive { active.append("麥克風使用中") }
            return active.joined(separator: "，")
        }
        return "目前沒有活動"
    }

    private func symbol(for kind: ActivityKind?) -> String {
        switch kind {
        case .face: return "faceid"
        case .research: return "waveform.path.ecg"
        case .agent: return "terminal"
        case .music: return "music.note"
        case .battery: return "battery.75"
        case .system: return "bell"
        case nil: return "circle.fill"
        }
    }

    @ViewBuilder
    private var privacyDots: some View {
        if privacy.anyActive {
            HStack(spacing: 3) {
                if privacy.cameraActive { Circle().fill(Color.green).frame(width: 6, height: 6) }
                if privacy.microphoneActive { Circle().fill(Color.orange).frame(width: 6, height: 6) }
            }
        }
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
        HStack(spacing: 9) {
            Image(systemName: symbol(for: item.kind)).font(.system(size: 14, weight: .medium)).foregroundColor(.white.opacity(0.9))
            Text(item.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 0)
            if secondaryCount > 0 { Text("+\(secondaryCount)").font(.system(size: 10, weight: .medium)).foregroundColor(.white.opacity(0.7)) }
            if let p = item.progress { Text("\(Int(p * 100))%").font(.system(size: 11, design: .monospaced)).foregroundColor(.white.opacity(0.75)) }
            privacyDots
        }
        if expanded {
            Text(item.detail.isEmpty ? "活動進行中" : item.detail).font(.system(size: 11)).foregroundColor(.white.opacity(0.75)).lineLimit(2)
            if let p = item.progress { ProgressView(value: p).progressViewStyle(LinearProgressViewStyle(tint: .white)) }
            ForEach(Array(activities.dropFirst().prefix(2)), id: \.id) { secondary in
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
        VStack(alignment: .leading, spacing: compactHeight ? 6 : 10) {
            HStack(spacing: 12) {
                artworkThumb(np.artworkData, size: compactHeight ? 32 : 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(np.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if !np.artist.isEmpty {
                        Text(np.artist).font(.system(size: 11)).foregroundColor(.white.opacity(0.68)).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                WaveformView(active: np.isPlaying)
                privacyDots
            }
            if !compactHeight, let p = np.progress {
                ProgressView(value: p)
                    .progressViewStyle(LinearProgressViewStyle(tint: .white))
                    .scaleEffect(x: 1, y: 0.75, anchor: .center)
            }
            HStack(spacing: 30) {
                Spacer(minLength: 0)
                Button(action: onPrevious) {
                    Image(systemName: "backward.fill").font(.system(size: 14))
                }.buttonStyle(.plain)
                Button(action: onPlayPause) {
                    Image(systemName: np.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 17))
                }.buttonStyle(.plain)
                Button(action: onNext) {
                    Image(systemName: "forward.fill").font(.system(size: 14))
                }.buttonStyle(.plain)
                Spacer(minLength: 0)
            }
            .foregroundColor(.white)
        }
    }

    @ViewBuilder
    private func nowPlayingContent(_ np: NowPlayingState) -> some View {
        if expanded {
            nowPlayingExpanded(np)
        } else {
            HStack(spacing: 0) {
                artworkThumb(np.artworkData, size: 15)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    WaveformView(active: np.isPlaying)
                    privacyDots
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
                Button(action: onTimerTogglePause) {
                    ZStack {
                        Circle().fill(accent.opacity(0.24)).frame(width: btnSize, height: btnSize)
                        Image(systemName: timer.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: compact ? 12 : 16, weight: .semibold))
                            .foregroundColor(accent)
                    }
                }.buttonStyle(.plain)
                Button(action: onTimerCancel) {
                    ZStack {
                        Circle().fill(Color.white.opacity(0.18)).frame(width: btnSize, height: btnSize)
                        Image(systemName: "xmark")
                            .font(.system(size: compact ? 11 : 15, weight: .semibold))
                            .foregroundColor(.white)
                    }
                }.buttonStyle(.plain)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 1) {
                Text(timer.isPaused ? "\(timer.label) · 已暫停" : timer.label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(accent.opacity(0.85))
                Text(timerText)
                    .font(.system(size: compact ? 19 : 26, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundColor(accent)
            }
        }
    }

    @ViewBuilder
    private func timerContent(_ timer: IslandTimer) -> some View {
        let accent = Color.orange
        if expanded {
            timerRowExpanded(timer)
        } else {
            HStack(spacing: 0) {
                Image(systemName: timer.isPaused ? "pause.circle.fill" : "timer")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(accent)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Text(timerText)
                        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundColor(accent)
                    privacyDots
                }
            }
        }
    }

    // 雙活動收合分離氣泡（對照 iPhone 0:52）：左側音樂主膠囊 + 6 pt 透明間隔 + 右側獨立橘色計時圓氣泡。
    @ViewBuilder
    private func splitCompactView(np: NowPlayingState, timer: IslandTimer, fillColor: Color) -> some View {
        HStack(spacing: 6) {
            ZStack {
                Capsule(style: .continuous).fill(fillColor)
                HStack(spacing: 0) {
                    artworkThumb(np.artworkData, size: 15)
                    Spacer(minLength: 6)
                    WaveformView(active: np.isPlaying)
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
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
    }

    @ViewBuilder
    private var idleContent: some View {
        if !expanded && !shelfItems.isEmpty {
            HStack(spacing: 0) {
                Image(systemName: "tray.full.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.cyan)
                Spacer(minLength: 6)
                Text("\(shelfItems.count) 個檔案")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.9))
                privacyDots
            }
        } else {
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                if !insideNotch && !privacy.anyActive {
                    Circle().fill(Color.white.opacity(0.24)).frame(width: 6, height: 6)
                }
                if expanded { Text("LegacyIsland").font(.system(size: 12, weight: .medium)) }
                privacyDots
                Spacer(minLength: 0)
            }
            if expanded {
                Text(privacy.anyActive ? spokenDetail : "目前沒有活動 · 可直接拖曳檔案至此")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }

    @ViewBuilder
    private var mainStackContent: some View {
        if showShelf || isDragHovered {
            FileShelfExpandedView(
                items: shelfItems,
                isDragHovered: isDragHovered,
                onRemove: onRemoveShelfItem,
                onClear: onClearShelf
            )
        } else if let item = activity {
            activityContent(item)
        } else if expanded && isSplitMusicTimer, let np = nowPlaying, let timer = timerState {
            // 雙活動展開堆疊（音樂控制＋倒數計時器）。
            nowPlayingExpanded(np, compactHeight: true)
            Divider().background(Color.white.opacity(0.18))
            timerRowExpanded(timer, compact: true)
        } else if let timer = timerState {
            timerContent(timer)
        } else if let np = nowPlaying {
            nowPlayingContent(np)
        } else {
            idleContent
        }
    }

    @ViewBuilder
    private func cardView(shape: IslandShape, fillColor: Color) -> some View {
        let isCompactPill = !expanded && activity == nil && (nowPlaying != nil || timerState != nil || !shelfItems.isEmpty)
        let baseHPad: CGFloat = expanded ? 18 : (isCompactPill ? 8 : 12)
        let hPad: CGFloat = baseHPad + (attached && expanded ? IslandPlacement.flareWidth : 0)
        ZStack {
            shape.fill(fillColor)
            VStack(alignment: .leading, spacing: 8) {
                mainStackContent
            }
            .padding(.horizontal, hPad)
            .padding(.vertical, expanded ? 14 : 0)
            .padding(.top, attached ? IslandPlacement.neckHeight : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(shape)
        .contentShape(shape)
        .onTapGesture(perform: toggle)
    }

    var body: some View {
        let shape = IslandShape(notchWidth: notchWidth)
        let fillColor: Color = notchWidth == nil ? Color(red: 0.035, green: 0.035, blue: 0.045) : .black
        let a11yLabel: String = activity?.title ?? timerState?.label ?? nowPlaying?.title ?? "LegacyIsland"
        Group {
            if !expanded && isSplitMusicTimer, let np = nowPlaying, let timer = timerState, notchWidth == nil {
                splitCompactView(np: np, timer: timer, fillColor: fillColor)
            } else {
                cardView(shape: shape, fillColor: fillColor)
            }
        }
        .foregroundColor(.white)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(a11yLabel)
        .accessibilityValue(spokenDetail)
        .accessibilityHint(expanded ? "收合" : "展開")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { toggle() }
    }
}
#endif
