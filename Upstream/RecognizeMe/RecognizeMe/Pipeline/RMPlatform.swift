// SPDX-License-Identifier: GPL-3.0-only
import CoreML

// Intel 不依賴 ANE；仍使用原版模型，不改變任何比對或活體門檻。
nonisolated enum RMPlatform {
    static var defaultComputeUnits: MLComputeUnits {
        #if arch(x86_64)
        return .cpuOnly
        #else
        return .all
        #endif
    }
}
