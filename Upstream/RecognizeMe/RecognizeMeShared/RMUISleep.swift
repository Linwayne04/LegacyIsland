// SPDX-License-Identifier: GPL-3.0-only
import Foundation

// 只供非認證的介面動畫及焦點等待；不替換認證、鎖定、活體檢查或逾時計時。
nonisolated enum RMUISleep {
    enum InvalidDelay: Error { case invalid }

    // 先驗證範圍，避免負值、非有限數值及 UInt64 溢位。
    static func nanoseconds(_ seconds: TimeInterval) throws -> UInt64 {
        guard seconds.isFinite, seconds >= 0,
              let value = UInt64(exactly: (seconds * 1_000_000_000).rounded(.up)) else {
            throw InvalidDelay.invalid
        }
        return value
    }

    static func seconds(_ value: TimeInterval) async throws {
        let ns = try nanoseconds(value)
        try Task.checkCancellation()
        if #available(macOS 13.0, *) {
            try await Task.sleep(for: .seconds(value))
        } else {
            // Monterey 的舊版非阻塞、可取消 sleep；僅作介面動畫回退。
            try await Task.sleep(nanoseconds: ns)
        }
    }
}
