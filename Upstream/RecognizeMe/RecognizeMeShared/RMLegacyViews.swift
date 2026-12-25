// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

// 使用原生舊版 Form 及 PreferenceKey；保留內容，允許舊系統捲動。
private struct RMHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
extension View {
    @ViewBuilder func rmGroupedForm() -> some View {
        if #available(macOS 13.0, *) { self.formStyle(.grouped) } else { self }
    }
    @ViewBuilder func rmScrollDisabled(_ disabled: Bool) -> some View {
        if #available(macOS 13.0, *) { self.scrollDisabled(disabled) } else { self }
    }
    @ViewBuilder func rmHideScrollBackground() -> some View {
        if #available(macOS 13.0, *) { self.scrollContentBackground(.hidden) } else { self }
    }
    func rmMeasureHeight(_ transform: @escaping (GeometryProxy) -> CGFloat, action: @escaping (CGFloat) -> Void) -> some View {
        background(GeometryReader { proxy in Color.clear.preference(key: RMHeightKey.self, value: transform(proxy)) })
            .onPreferenceChange(RMHeightKey.self, perform: action)
    }
    @ViewBuilder func rmLockTransition(_ animated: Bool) -> some View {
        if #available(macOS 15.0, *) {
            self.contentTransition(animated ? .symbolEffect(.replace.upUp.byLayer) : .identity)
        } else { self }
    }
}

// 僅供介面形變，舊系統的 response 與新版 perceptual duration 並非完全等價。
nonisolated enum RMUIAnimation {
    static func criticallyDamped(duration: Double) -> Animation {
        if #available(macOS 14.0, *) {
            return .spring(duration: duration, bounce: 0.0)
        }
        return .spring(response: duration, dampingFraction: 1.0, blendDuration: 0.0)
    }
}
