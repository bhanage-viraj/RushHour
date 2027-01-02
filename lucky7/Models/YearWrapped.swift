// Models/YearWrapped.swift
// The numbers and persona behind "Wrapped 2026", worked out from saved sessions and breaks.

import Foundation

enum WrappedPersona: String {
    case uTurn = "U-Turn"
    case nightRider = "Night Rider"
    case longHauler = "Long Hauler"
    case coneStopper = "Cone Stopper"
}

struct YearWrapped {
    static let year = 2026

    /// This year's sessions, oldest first.
    let sessions: [Session]
    let focusSeconds: TimeInterval
    /// Shown to everyone, also below the handoff's 5 sessions. Without it the train has no title.
    let favouriteDay: String
    let longestSession: Session
    /// Breaks taken in sessions that were still finished.
    let comebacks: Int
    let persona: WrappedPersona

    /// "42h 10m"
    var hours: String { TimeFormatter.shortDuration(focusSeconds) }

    /// nil until 1 January 2027, and when nothing was recorded in 2026.
    init?(sessions allSessions: [Session], distractions: [Distraction], timeZone: TimeZone = .current) {
        // Always Gregorian. On a phone set to the Buddhist calendar, 2026 is the year 2569.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "en_US")   // the titles around the day name are English

        guard calendar.component(.year, from: .now) > Self.year else { return nil }

        let sessions = allSessions
            .filter { calendar.component(.year, from: $0.startTime) == Self.year }
            .sorted { $0.startTime < $1.startTime }
        guard let longest = sessions.max(by: { $0.focusDuration() < $1.focusDuration() }) else { return nil }

        let total = sessions.reduce(0) { $0 + $1.focusDuration() }

        // One second of slack, a finished session can land a hair under its planned time.
        let finishedIds = Set(sessions.filter { $0.focusDuration() >= $0.duration - 1 }.map(\.id))
        let comebacks = distractions.filter { $0.reasonSubmitted && finishedIds.contains($0.sessionId) }.count

        var secondsPerWeekday = Array(repeating: 0.0, count: 7)   // Sunday first, like weekdaySymbols
        for session in sessions {
            secondsPerWeekday[calendar.component(.weekday, from: session.startTime) - 1] += session.focusDuration()
        }
        let topDay = secondsPerWeekday.firstIndex(of: secondsPerWeekday.max()!)!

        // By the clock, breaks included. We only know when a session started and ended.
        let clockSeconds = sessions.reduce(0) { $0 + $1.actualDuration }
        let nightSeconds = sessions.reduce(0) { $0 + Self.nightSeconds(in: $1, calendar: calendar) }

        self.sessions = sessions
        focusSeconds = total
        favouriteDay = calendar.weekdaySymbols[topDay]
        longestSession = longest
        self.comebacks = comebacks

        // Order matters, the first match wins.
        if comebacks >= 3 && comebacks * 2 >= sessions.count {
            persona = .uTurn
        } else if nightSeconds > clockSeconds / 2 {
            persona = .nightRider
        } else if total / Double(sessions.count) >= 90 * 60 {
            persona = .longHauler
        } else {
            persona = .coneStopper
        }
    }

    /// How much of the session falls between 20:00 and 04:00.
    private static func nightSeconds(in session: Session, calendar: Calendar) -> TimeInterval {
        let start = session.startTime
        let end = start.addingTimeInterval(session.actualDuration)
        var seconds: TimeInterval = 0

        // Begin a day early, at 01:00 you're still in the night that began yesterday.
        var day = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: start))!
        while day < end {
            let nextDay = calendar.date(byAdding: .day, value: 1, to: day)!
            let nightStart = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: day)!
            let nightEnd = calendar.date(bySettingHour: 4, minute: 0, second: 0, of: nextDay)!
            seconds += max(0, min(end, nightEnd).timeIntervalSince(max(start, nightStart)))
            day = nextDay
        }
        return seconds
    }
}
