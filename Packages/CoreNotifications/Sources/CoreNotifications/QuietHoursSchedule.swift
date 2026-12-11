import Foundation

/// Wall-clock time of day in 24-hour format (`HH:mm`).
public struct TimeOfDay: Equatable, Hashable, Comparable, Sendable {
    public let hour: Int
    public let minute: Int

    public var totalMinutes: Int {
        hour * 60 + minute
    }

    public init?(hour: Int, minute: Int) {
        guard (0 ... 23).contains(hour), (0 ... 59).contains(minute) else {
            return nil
        }
        self.hour = hour
        self.minute = minute
    }

    public init?(hhmm: String) {
        let parts = hhmm.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":")
        guard parts.count == 2,
              let parsedHour = Int(parts[0]),
              let parsedMinute = Int(parts[1]) else {
            return nil
        }
        self.init(hour: parsedHour, minute: parsedMinute)
    }

    public static func < (lhs: TimeOfDay, rhs: TimeOfDay) -> Bool {
        lhs.totalMinutes < rhs.totalMinutes
    }

    public static let defaultReminder = TimeOfDay(hour: 8, minute: 30) ?? TimeOfDay(uncheckedHour: 8, minute: 30)
    public static let defaultQuietStart = TimeOfDay(hour: 22, minute: 0) ?? TimeOfDay(uncheckedHour: 22, minute: 0)
    public static let defaultQuietEnd = TimeOfDay(hour: 8, minute: 0) ?? TimeOfDay(uncheckedHour: 8, minute: 0)

    private init(uncheckedHour: Int, minute: Int) {
        self.hour = uncheckedHour
        self.minute = minute
    }
}

/// Pure deterministic Quiet Hours and morning reminder delivery math.
public struct QuietHoursSchedule: Equatable, Hashable, Sendable {
    public let reminderTime: TimeOfDay
    public let quietStart: TimeOfDay
    public let quietEnd: TimeOfDay
    public let timeZone: TimeZone

    public init(
        reminderTime: TimeOfDay = .defaultReminder,
        quietStart: TimeOfDay = .defaultQuietStart,
        quietEnd: TimeOfDay = .defaultQuietEnd,
        timeZone: TimeZone = .current
    ) {
        self.reminderTime = reminderTime
        self.quietStart = quietStart
        self.quietEnd = quietEnd
        self.timeZone = timeZone
    }

    public init(
        reminderTimeHHMM: String,
        quietStartHHMM: String,
        quietEndHHMM: String,
        timezoneIdentifier: String
    ) {
        self.reminderTime = TimeOfDay(hhmm: reminderTimeHHMM) ?? .defaultReminder
        self.quietStart = TimeOfDay(hhmm: quietStartHHMM) ?? .defaultQuietStart
        self.quietEnd = TimeOfDay(hhmm: quietEndHHMM) ?? .defaultQuietEnd
        self.timeZone = TimeZone(identifier: timezoneIdentifier) ?? .current
    }

    /// Returns `true` when `date` falls inside the configured quiet window in `timeZone`.
    public func isInQuietHours(_ date: Date) -> Bool {
        guard quietStart != quietEnd else { return false }
        let minutes = minutesSinceMidnight(for: date)
        if quietStart > quietEnd {
            // Overnight window (e.g. 22:00 -> 08:00).
            return minutes >= quietStart.totalMinutes || minutes < quietEnd.totalMinutes
        }
        // Same-day window (e.g. 13:00 -> 15:00).
        return minutes >= quietStart.totalMinutes && minutes < quietEnd.totalMinutes
    }

    /// Computes the earliest allowed delivery timestamp at or after `candidateDate`
    /// that respects both Quiet Hours and (optionally) the morning reminder time.
    public func nextAllowedDeliveryDate(
        for candidateDate: Date,
        alignToMorningReminder: Bool = true
    ) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        let targetTime = effectiveWakeTime(alignToMorningReminder: alignToMorningReminder)
        var adjusted = candidateDate

        if isInQuietHours(adjusted) {
            adjusted = nextOccurrence(of: targetTime, after: adjusted, calendar: calendar)
        } else if alignToMorningReminder {
            let currentMinutes = minutesSinceMidnight(for: adjusted)
            if currentMinutes < reminderTime.totalMinutes {
                if let morningToday = dateOnSameDay(as: adjusted, at: reminderTime, calendar: calendar),
                   !isInQuietHours(morningToday) {
                    adjusted = morningToday
                }
            }
        }

        // Final safety pass in case reminderTime itself fell inside quiet hours.
        if isInQuietHours(adjusted) {
            adjusted = nextOccurrence(of: quietEnd, after: adjusted, calendar: calendar)
        }
        return adjusted
    }

    private func effectiveWakeTime(alignToMorningReminder: Bool) -> TimeOfDay {
        guard alignToMorningReminder else { return quietEnd }
        if !isMinuteInQuietWindow(reminderTime.totalMinutes), reminderTime >= quietEnd {
            return reminderTime
        }
        return quietEnd
    }

    private func isMinuteInQuietWindow(_ minute: Int) -> Bool {
        guard quietStart != quietEnd else { return false }
        if quietStart > quietEnd {
            return minute >= quietStart.totalMinutes || minute < quietEnd.totalMinutes
        }
        return minute >= quietStart.totalMinutes && minute < quietEnd.totalMinutes
    }

    private func minutesSinceMidnight(for date: Date) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }

    private func dateOnSameDay(as date: Date, at time: TimeOfDay, calendar: Calendar) -> Date? {
        var components = calendar.dateComponents([.year, .month, .day], from: date)
        components.hour = time.hour
        components.minute = time.minute
        components.second = 0
        return calendar.date(from: components)
    }

    private func nextOccurrence(of time: TimeOfDay, after date: Date, calendar: Calendar) -> Date {
        if let sameDay = dateOnSameDay(as: date, at: time, calendar: calendar), sameDay >= date {
            return sameDay
        }
        if let nextDay = calendar.date(byAdding: .day, value: 1, to: date),
           let nextMorning = dateOnSameDay(as: nextDay, at: time, calendar: calendar) {
            return nextMorning
        }
        return date
    }
}
