// SPDX-License-Identifier: GPL-3.0-only
// 獨立桌面 UI 預覽，只重用原版環形繪圖元件，無攝影機、模型、登入或 IPC。
import SwiftUI

@main struct EnrollmentRingPreview: App {
    var body: some Scene {
        WindowGroup("RecognizeMe 介面預覽（模擬）") { RingPreviewView() }
    }
}

private struct RingPreviewView: View {
    @State private var step = 0
    private let labels = ["初始", "展開", "四向註冊", "頂部完成", "右側完成", "底部完成", "四向完成", "合併", "收縮及勾號"]
    private var stage: RingStage {
        switch step {
        case 0: return .initial
        case 1: return .expanded
        case 2...6: return .segmented
        case 7: return .connected
        default: return .contracted
        }
    }
    private var fills: RingFillState {
        RingFillState(topFilled: step >= 3, rightFilled: step >= 4, bottomFilled: step >= 5, leftFilled: step >= 6)
    }
    var body: some View {
        VStack(spacing: 16) {
            Text("模擬資料 · 不進行人臉辨識或登入").font(.caption)
            ZStack {
                RoundedRectangle(cornerRadius: 28).fill(Color(red: 0.16, green: 0.20, blue: 0.27))
                // 合成背景供半透明材質觀察；不用真實人臉或攝影畫面。
                FaceGlyphView(sizing: .fitSquare(diameter: 142), tintColor: .white.opacity(0.40))
                CaptureOverlayStageView(stage: stage, fillState: fills, showCheckmark: step == 8, isPreviewBlurred: step == 8)
            }
            .frame(width: 280, height: 280)
            Text(labels[step]).font(.headline)
            HStack {
                Button("上一步") { step = max(0, step - 1) }.disabled(step == 0)
                Button("下一步") { step = min(labels.count - 1, step + 1) }.disabled(step == labels.count - 1)
                Button("重置") { step = 0 }
            }
            Text("\(step + 1) / \(labels.count)").font(.caption)
        }
        .padding(24)
        .frame(minWidth: 360, minHeight: 420)
    }
}
