import Foundation

public struct CalendarEvent: Hashable, Identifiable, Sendable {
    public struct Travel: Hashable, Sendable {
        public let duration: TimeInterval
        public let isWalk: Bool

        public init(duration: TimeInterval, isWalk: Bool) {
            self.duration = duration
            self.isWalk = isWalk
        }
    }

    public let id: String
    public let title: String
    public let start: Date
    public let end: Date
    public let place: String?
    public let meetingURL: URL?
    public var travel: Travel?

    public init(id: String, title: String, start: Date, end: Date, place: String? = nil, meetingURL: URL? = nil, travel: Travel? = nil) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.place = place
        self.meetingURL = meetingURL
        self.travel = travel
    }

    static let notice: TimeInterval = 30 * 60
    private static let travelMargin: TimeInterval = 10 * 60
    /// A meeting that began stays joinable this long, unless it ends sooner.
    private static let lateness: TimeInterval = 15 * 60

    /// Half an hour before the event, or earlier when the way there takes longer.
    var noticeDate: Date {
        start - max(Self.notice, travel.map { $0.duration + Self.travelMargin } ?? 0)
    }

    func isDue(at now: Date) -> Bool {
        now >= noticeDate && now < min(end, start + Self.lateness)
    }

    /// Joins the meeting, or shows the event in Calendar.
    public var url: URL { meetingURL ?? calendarURL }

    private var calendarURL: URL {
        let path = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return URL(string: "ical://ekevent/\(path)?method=show&options=more")!
    }

    public func countdown(at now: Date) -> String {
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 { return "Now" }
        return minutes < 60 ? "In \(minutes) min" : "In \(minutes / 60) h \(minutes % 60) min"
    }

    /// When to leave, for events elsewhere.
    public func travelSummary(at now: Date) -> String? {
        guard let travel else { return nil }
        let minutes = Int((travel.duration / 60).rounded(.up))
        let leave = start - travel.duration
        let way = "\(minutes) min \(travel.isWalk ? "walk" : "drive")"
        return leave <= now ? "\(way), leave now" : "\(way), leave at \(leave.formatted(date: .omitted, time: .shortened))"
    }
}

/// Finds the video call of an event in its link, place or notes.
enum MeetingLink {
    private static let hosts = [
        "zoom.us", "zoomgov.com", "meet.google.com", "teams.microsoft.com", "teams.live.com", "teams.cloud.microsoft",
        "webex.com", "facetime.apple.com", "whereby.com", "meet.jit.si", "chime.aws", "gotomeeting.com", "gather.town",
        "app.slack.com", "meet.around.co", "riverside.fm",
    ]

    static func find(in texts: [String?]) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for text in texts.compactMap(\.self) {
            for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let url = match.url, url.scheme == "https" || url.scheme == "http", let host = url.host()?.lowercased(),
                      url.path().count > 1, hosts.contains(where: { host == $0 || host.hasSuffix(".\($0)") }) else { continue }
                return url
            }
        }
        return nil
    }
}
