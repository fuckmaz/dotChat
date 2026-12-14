import Foundation

enum MessageHistoryRange: String, CaseIterable {
    static let preferenceKey = "messageHistoryRange"
    case day, week, month, threeMonths, sixMonths, year, forever

    var title: String {
        switch self {
        case .day: "Past day"
        case .week: "Past week"
        case .month: "Past month"
        case .threeMonths: "Past 3 months"
        case .sixMonths: "Past 6 months"
        case .year: "Past year"
        case .forever: "Forever"
        }
    }

    func cutoff(relativeTo now: Date, calendar: Calendar = .current) -> Date? {
        let days: Int
        switch self {
        case .day: days = 1
        case .week: days = 7
        case .month: return calendar.date(byAdding: .month, value: -1, to: now)
        case .threeMonths: return calendar.date(byAdding: .month, value: -3, to: now)
        case .sixMonths: return calendar.date(byAdding: .month, value: -6, to: now)
        case .year: return calendar.date(byAdding: .year, value: -1, to: now)
        case .forever: return nil
        }
        return calendar.date(byAdding: .day, value: -days, to: now)
    }
}
