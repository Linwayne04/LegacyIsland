import Foundation
import IslandCore

// 接受 JSON 事件，方便 RecognizeMe 或 AI Agent 透過本機程序呼叫。
// 只傳遞顯示資訊；請勿放入密碼、人臉資料或 API 金鑰。
let args = CommandLine.arguments
if args.count != 3 || !["emit", "face"].contains(args[1]) {
    print("Usage: islandctl emit|face '<activity JSON>'")
    exit(2)
}
// 專用人臉事件只有固定列舉與進度，不接受任意認證結果。
if args[1] == "face" {
    guard args[2].utf8.count <= 512, let event = try? JSONDecoder().decode(FaceEvent.self, from: Data(args[2].utf8)), event.isValid else { fputs("Invalid face event.\n", stderr); exit(2) }
    #if os(macOS)
    DistributedNotificationCenter.default().postNotificationName(FaceEvent.notification, object: nil, userInfo: ["json": args[2]], deliverImmediately: true)
    print("Face event posted (display only).")
    #else
    print("Face event validated; macOS transport unavailable.")
    #endif
    exit(0)
}
guard args[2].utf8.count <= 4096,
      let event = try? JSONDecoder().decode(Activity.self, from: Data(args[2].utf8)), event.isValid,
      event.id.utf8.count <= 119 else {
    fputs("Invalid activity JSON or values.\n", stderr); exit(2)
}
#if os(macOS)
DistributedNotificationCenter.default().postNotificationName(Activity.notification, object: nil, userInfo: ["json": args[2]], deliverImmediately: true)
print("Event posted; display acknowledgement is not available.")
#else
print("Event validated; macOS notification transport unavailable on Linux.")
#endif
