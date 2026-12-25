import Foundation
@main struct TestUISleep {
    static func main() async throws {
        // 驗證秒數轉換、拒絕非法輸入、Task 取消。
        let values: [(Double, UInt64)] = [(0,0),(1,1_000_000_000),(0.25,250_000_000),(0.0000000005,1)]
        for (seconds, expected) in values { let actual = try RMUISleep.nanoseconds(seconds); precondition(actual == expected) }
        for value in [-1.0,Double.nan,Double.infinity,Double.greatestFiniteMagnitude] {
            do { _ = try RMUISleep.nanoseconds(value); fatalError("invalid delay accepted") } catch RMUISleep.InvalidDelay.invalid {}
        }
        let task=Task { try await RMUISleep.seconds(30) }; task.cancel()
        do { try await task.value; fatalError("cancel not propagated") } catch is CancellationError {}
        print("9 checks passed (4 valid values, 4 invalid values, cancellation); Linux only")
    }
}
