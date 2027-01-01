import Foundation

// 即將開始或進行中的行事曆會議模型（純邏輯，跨平台可單元測試）。
public struct UpcomingMeeting: Equatable, Identifiable {
    public let id: String
    public let title: String
    public let calendarName: String
    public let startDate: TimeInterval
    public let endDate: TimeInterval
    public let meetingURL: String?
    public let location: String?

    public static let imminentLeadSeconds: TimeInterval = 15 * 60

    public init(
        id: String,
        title: String,
        calendarName: String,
        startDate: TimeInterval,
        endDate: TimeInterval,
        meetingURL: String? = nil,
        location: String? = nil
    ) {
        self.id = id
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名行程" : title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.calendarName = calendarName
        self.startDate = startDate
        self.endDate = max(startDate, endDate)
        self.meetingURL = meetingURL
        self.location = location
    }

    public func isOngoing(now: TimeInterval) -> Bool {
        now >= startDate && now < endDate
    }

    public func isImminent(now: TimeInterval) -> Bool {
        guard now < endDate else { return false }
        return (startDate - now) <= Self.imminentLeadSeconds
    }

    // 收合膠囊精簡倒數標籤（例如 "8分後"、"即將開始"、"進行中"）。
    public func compactStatus(now: TimeInterval) -> String {
        if isOngoing(now: now) { return "進行中" }
        let rem = max(0, startDate - now)
        if rem < 60 { return "即將開始" }
        let mins = Int(ceil(rem / 60.0))
        return "\(mins)分後"
    }

    public func detailText(now: TimeInterval) -> String {
        let calSuffix = calendarName.isEmpty ? "" : " · \(calendarName)"
        if isOngoing(now: now) {
            let leftMins = max(1, Int(ceil((endDate - now) / 60.0)))
            return "進行中 · 剩餘 \(leftMins) 分鐘\(calSuffix)"
        }
        let rem = max(0, startDate - now)
        if rem < 60 {
            return "即將開始\(calSuffix)"
        }
        let mins = Int(ceil(rem / 60.0))
        return "\(mins) 分鐘後開始\(calSuffix)"
    }
}

// 從行事曆 URL、地點與備註中擷取常見視訊會議連結（Zoom / Meet / Teams / Webex / FaceTime / Jitsi）。
public enum MeetingLinkExtractor {
    private static let meetingHosts = [
        "zoom.us",
        "meet.google.com",
        "teams.microsoft.com",
        "teams.live.com",
        "webex.com",
        "facetime.apple.com",
        "meet.jit.si",
        "discord.gg"
    ]

    public static func extract(url: String?, location: String?, notes: String?) -> String? {
        for raw in [url, location, notes].compactMap({ $0 }) {
            if let found = firstMeetingURL(in: raw) {
                return found
            }
        }
        return nil
    }

    private static func firstMeetingURL(in text: String) -> String? {
        guard !text.isEmpty,
              let regex = try? NSRegularExpression(pattern: "https?://[A-Za-z0-9._~:/?#\\[\\]@!$&'()*+,;=%-]+", options: [.caseInsensitive]) else {
            return nil
        }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        for match in matches {
            let raw = ns.substring(with: match.range)
            let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:)]}>\"'"))
            guard let parsed = URL(string: trimmed),
                  let host = parsed.host?.lowercased() else { continue }
            if meetingHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
                return trimmed
            }
        }
        return nil
    }
}

// 靈動島快速便條（Scratchpad）純邏輯資料模型，限制長度並提供統計資訊。
public struct ScratchpadStore: Equatable {
    public static let maxLength = 4000
    public private(set) var text: String

    public init(text: String = "") {
        self.text = String(text.prefix(Self.maxLength))
    }

    public mutating func update(_ newText: String) {
        text = String(newText.prefix(Self.maxLength))
    }

    public mutating func clear() {
        text = ""
    }

    public var hasContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var characterCount: Int {
        text.count
    }

    public var lineCount: Int {
        guard !text.isEmpty else { return 0 }
        return text.components(separatedBy: .newlines).count
    }
}
