import Foundation
import CoreData

/// How loudly a newly saved record announces itself.
///
/// A record is news when it beats one that was standing before today. Pushing the
/// same record further on the same day is that achievement still growing, and a
/// period's first record beat nothing, so a drive on January 1 doesn't alert on
/// every fix while a fallen record still alerts the moment it falls.
enum RecordAlert {
    /// The first record of its period
    case none
    /// Beats a record set earlier the same day: only updates today's banner, silently
    case quiet
    /// Beats a record that was standing before today
    case alert

    /// Call before saving the new row. "Earlier today" is read from the saved rows as
    /// well as from `previous`, because a wizard-chosen record takes its slot back on
    /// every relaunch and would otherwise look freshly beaten each time.
    nonisolated static func forNewRecord(beating previous: RecordDetail?, type: String, timeFrame: TimeFrame,
                                         at date: Date, calendar: Calendar = .current,
                                         in context: NSManagedObjectContext) -> RecordAlert {
        guard let previous, timeFrame != .daily else { return .none }
        guard let today = calendar.dateInterval(of: .day, for: date) else { return .alert }
        if previous.timestamp >= today.start { return .quiet }

        let request: NSFetchRequest<RecordHistoryEntry> = RecordHistoryEntry.fetchRequest()
        request.predicate = NSPredicate(
            format: "recordType == %@ AND timeFrame IN %@ AND timestamp >= %@ AND timestamp < %@",
            type, timeFrame == .allTime ? lifetimeTimeFrameVariations : [timeFrame.rawValue],
            today.start as NSDate, today.end as NSDate
        )
        let setToday = (try? context.count(for: request)) ?? 0
        return setToday > 0 ? .quiet : .alert
    }

    /// Silent when the user has switched this timeframe's alerts off
    nonisolated func ifEnabled(_ enabled: Bool) -> RecordAlert {
        enabled ? self : .none
    }

    /// The one thing to do for a record type after a fix or photo
    enum Announcement: Equatable {
        /// Alert, naming this timeframe
        case post(TimeFrame)
        /// Silently update today's banner if it is about one of these
        case refresh(Set<TimeFrame>)
    }

    nonisolated static func announcement(for alerts: [TimeFrame: RecordAlert]) -> Announcement? {
        let fallen = Set(alerts.filter { $0.value == .alert }.keys)
        if let best = TimeFrame.mostSignificant(of: fallen) { return .post(best) }
        let improved = Set(alerts.filter { $0.value == .quiet }.keys)
        return improved.isEmpty ? nil : .refresh(improved)
    }

    /// Whether a quiet improvement should update a banner that is still on screen:
    /// only today's banner, and only if it is about a timeframe that improved
    nonisolated static func shouldRefresh(banner timeFrame: TimeFrame, deliveredAt: Date,
                                          improved: Set<TimeFrame>, now: Date = Date(),
                                          calendar: Calendar = .current) -> Bool {
        improved.contains(timeFrame) && calendar.isDate(deliveredAt, inSameDayAs: now)
    }
}
