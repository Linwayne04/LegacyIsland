import Foundation
import IslandCore

// LegacyIsland 指令列控制工具：
// 1. emit / face：傳送活動或人臉顯示狀態 JSON（僅傳遞顯示資訊，禁止機敏資料）。
// 2. timer / toggle / shelf：從終端機或自動化腳本直接控制內建計時器與膠囊展開狀態。
private func printUsage() {
    print("""
    Usage:
      islandctl emit '<activity JSON>'
      islandctl face '<face JSON>'
      islandctl toggle
      islandctl shelf
      islandctl clipboard
      islandctl audio
      islandctl mic-mute
      islandctl note
      islandctl keep-awake
      islandctl calc '<expression or unit conversion>'
      islandctl timer start <duration: 90 | 5m | 25m | 1h30m> [label]
      islandctl timer pause
      islandctl timer cancel
    """)
}

private func postControl(_ command: IslandControlCommand) -> Never {
    guard command.isValid, let data = try? JSONEncoder().encode(command),
          let json = String(data: data, encoding: .utf8) else {
        fputs("Invalid control command.\n", stderr)
        exit(2)
    }
    #if os(macOS)
    DistributedNotificationCenter.default().postNotificationName(
        IslandControlCommand.notification,
        object: nil,
        userInfo: ["json": json],
        deliverImmediately: true
    )
    print("Control command sent: \(command.action.rawValue)")
    #else
    print("Control command validated; macOS transport unavailable on Linux.")
    #endif
    exit(0)
}

let args = CommandLine.arguments
guard args.count >= 2 else {
    printUsage()
    exit(2)
}

switch args[1] {
case "toggle":
    postControl(IslandControlCommand(action: .toggle))

case "shelf":
    postControl(IslandControlCommand(action: .toggleShelf))

case "clipboard":
    postControl(IslandControlCommand(action: .toggleClipboard))

case "audio":
    postControl(IslandControlCommand(action: .toggleAudioOutputs))

case "mic-mute":
    postControl(IslandControlCommand(action: .toggleMicMute))

case "note":
    postControl(IslandControlCommand(action: .toggleScratchpad))

case "keep-awake":
    postControl(IslandControlCommand(action: .toggleKeepAwake))

case "calc":
    guard args.count >= 3 else {
        fputs("Usage: islandctl calc '(1440 - 176) / 2'\n", stderr)
        exit(2)
    }
    let expr = args[2...].joined(separator: " ")
    guard let res = QuickExpressionEvaluator.evaluate(expr) else {
        fputs("Unable to evaluate expression: \(expr)\n", stderr)
        exit(2)
    }
    print(res.formatted)
    exit(0)

case "timer":
    guard args.count >= 3 else { printUsage(); exit(2) }
    switch args[2] {
    case "start":
        guard args.count >= 4, let seconds = DurationParser.parse(args[3]) else {
            fputs("Invalid timer duration. Example: 90, 5m, 25m, 1h30m\n", stderr)
            exit(2)
        }
        let label = args.count >= 5 ? args[4...].joined(separator: " ") : "計時器"
        postControl(IslandControlCommand(action: .timerStart, duration: seconds, label: String(label.prefix(32))))
    case "pause":
        postControl(IslandControlCommand(action: .timerTogglePause))
    case "cancel":
        postControl(IslandControlCommand(action: .timerCancel))
    default:
        printUsage()
        exit(2)
    }

case "face":
    guard args.count == 3, args[2].utf8.count <= 512,
          let event = try? JSONDecoder().decode(FaceEvent.self, from: Data(args[2].utf8)),
          event.isValid else {
        fputs("Invalid face event.\n", stderr)
        exit(2)
    }
    #if os(macOS)
    DistributedNotificationCenter.default().postNotificationName(
        FaceEvent.notification,
        object: nil,
        userInfo: ["json": args[2]],
        deliverImmediately: true
    )
    print("Face event posted (display only).")
    #else
    print("Face event validated; macOS transport unavailable.")
    #endif

case "emit":
    guard args.count == 3, args[2].utf8.count <= 4096,
          let event = try? JSONDecoder().decode(Activity.self, from: Data(args[2].utf8)),
          event.isValid, event.id.utf8.count <= 119 else {
        fputs("Invalid activity JSON or values.\n", stderr)
        exit(2)
    }
    #if os(macOS)
    DistributedNotificationCenter.default().postNotificationName(
        Activity.notification,
        object: nil,
        userInfo: ["json": args[2]],
        deliverImmediately: true
    )
    print("Event posted; display acknowledgement is not available.")
    #else
    print("Event validated; macOS notification transport unavailable on Linux.")
    #endif

default:
    printUsage()
    exit(2)
}
