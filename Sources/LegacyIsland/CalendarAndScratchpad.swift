#if os(macOS)
import Darwin
import EventKit
import Foundation
import IslandCore

// 透過官方 EventKit 唯讀監測即將開始或進行中的 macOS 行事曆會議（未授權前絕不主動跳窗打擾）。
final class CalendarEventMonitor {
    private let store = EKEventStore()
    private var observer: NSObjectProtocol?
    private var dismissedEventIDs: Set<String> = []
    var onStoreChanged: (() -> Void)?

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: store,
            queue: .main
        ) { [weak self] _ in
            self?.onStoreChanged?()
        }
    }

    deinit {
        if let obs = observer {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    var authorizationStatus: EKAuthorizationStatus {
        EKEventStore.authorizationStatus(for: .event)
    }

    var isAuthorized: Bool {
        authorizationStatus == .authorized
    }

    func requestAccess(completion: @escaping (Bool) -> Void) {
        store.requestAccess(to: .event) { granted, _ in
            DispatchQueue.main.async {
                completion(granted)
            }
        }
    }

    func dismiss(eventID: String) {
        dismissedEventIDs.insert(eventID)
    }

    // 查詢目前 15 分鐘內將開始或正在進行的非全天行程；若尚未授權則安全回傳 nil。
    func nextImminentMeeting(nowDate: Date = Date()) -> UpcomingMeeting? {
        guard isAuthorized else { return nil }
        let startWindow = nowDate.addingTimeInterval(-30 * 60)
        let endWindow = nowDate.addingTimeInterval(UpcomingMeeting.imminentLeadSeconds + 60)
        let predicate = store.predicateForEvents(withStart: startWindow, end: endWindow, calendars: nil)
        let events = store.events(matching: predicate)

        let nowTs = nowDate.timeIntervalSince1970
        var candidates: [UpcomingMeeting] = []
        for ev in events {
            guard !ev.isAllDay else { continue }
            guard let start = ev.startDate, let end = ev.endDate, end > nowDate else { continue }
            if let attendees = ev.attendees,
               attendees.contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }) {
                continue
            }
            let id = ev.eventIdentifier ?? "\(ev.title ?? ""):\(Int(start.timeIntervalSince1970))"
            guard !dismissedEventIDs.contains(id) else { continue }
            let link = MeetingLinkExtractor.extract(
                url: ev.url?.absoluteString,
                location: ev.location,
                notes: ev.notes
            )
            let meeting = UpcomingMeeting(
                id: id,
                title: ev.title ?? "行程提醒",
                calendarName: ev.calendar?.title ?? "",
                startDate: start.timeIntervalSince1970,
                endDate: end.timeIntervalSince1970,
                meetingURL: link,
                location: ev.location
            )
            if meeting.isImminent(now: nowTs) {
                candidates.append(meeting)
            }
        }
        // 優先顯示即將開始（尚未開始但最接近）的會議，其次是進行中的會議。
        return candidates.sorted { lhs, rhs in
            let lOngoing = lhs.isOngoing(now: nowTs)
            let rOngoing = rhs.isOngoing(now: nowTs)
            if lOngoing != rOngoing { return !lOngoing }
            return lhs.startDate < rhs.startDate
        }.first
    }
}

// 輕量本機便條儲存（~/Library/Application Support/LegacyIsland/scratchpad.txt）。
final class ScratchpadPersistence {
    private let fileURL: URL

    init() {
        let baseHome: String
        if geteuid() == 0, let console = Self.consoleUserHome() {
            baseHome = console
        } else {
            baseHome = NSHomeDirectory()
        }
        fileURL = URL(fileURLWithPath: baseHome)
            .appendingPathComponent("Library/Application Support/LegacyIsland/scratchpad.txt")
    }

    private static func consoleUserHome() -> String? {
        var st = stat()
        guard stat("/dev/console", &st) == 0,
              let pw = getpwuid(st.st_uid),
              let dir = pw.pointee.pw_dir else { return nil }
        return String(cString: dir)
    }

    func load() -> String {
        (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
    }

    func save(_ text: String) {
        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? text.write(to: fileURL, atomically: true, encoding: .utf8)
    }
}
#endif
