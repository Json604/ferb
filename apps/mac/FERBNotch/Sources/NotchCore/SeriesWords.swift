import Foundation

/// A repeating arrival's series in a sentence (cards.arrival.reminder, Repeating): "Next one tomorrow at 9:00 AM.",
/// "4 days until it ends, last day Fri 5 Dec.", at the minute and never in seconds.
public enum SeriesWords {
    public static func line(_ target: CountdownTarget, now: Date, calendar: Calendar = .current) -> String {
        switch target {
        case .nextRun(let next):
            return "Next one " + when(next, now: now, calendar: calendar) + "."
        case .end(let end):
            let lastDay = CountdownTarget.lastDay(of: end, calendar: calendar)
            let last = lastDay ?? end
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                               to: calendar.startOfDay(for: last)).day ?? 0
            if days >= 1 {
                return "\(days) day\(days == 1 ? "" : "s") until it ends, last day \(short(last, calendar: calendar))."
            }
            return lastDay == nil ? "It ends today at \(time(end))." : "It ends today."
        }
    }

    /// "today at 9:00 AM", "tomorrow at 9:00 AM", "on Friday at 9:00 AM", "on Fri 12 Dec at 9:00 AM".
    static func when(_ date: Date, now: Date, calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: date)).day ?? 0
        let at = " at " + time(date)
        if days == 0 { return "today" + at }
        if days == 1 { return "tomorrow" + at }
        if days > 1 && days < 7 { return "on " + date.formatted(.dateTime.weekday(.wide)) + at }
        return "on " + short(date, calendar: calendar) + at
    }

    /// "Fri 5 Dec" in the Mac's own order for its region.
    static func short(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return formatter.string(from: date).replacingOccurrences(of: ",", with: "")
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
}
