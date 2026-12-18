import Foundation

/// Status filter of the case list. "Fehler" covers every case that cannot
/// produce values without a new screenshot.
enum CaseListFilter: String, CaseIterable, Identifiable {
    case all
    case review
    case incomplete
    case failed

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .all: "Alle"
        case .review: "Zu prüfen"
        case .incomplete: "Unvollständig"
        case .failed: "Fehler"
        }
    }

    func includes(_ status: StoredCaseStatus) -> Bool {
        switch self {
        case .all: true
        case .review: status == .needsReview
        case .incomplete: status == .incomplete
        case .failed: status == .failed || status == .unsupportedLayout
        }
    }
}

enum CaseListGrouping: String, CaseIterable, Identifiable {
    case day
    case week
    case month

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .day: "Tag"
        case .week: "Woche"
        case .month: "Monat"
        }
    }

    fileprivate var component: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
    }
}

enum CaseListOrder: String, CaseIterable, Identifiable {
    case newestFirst
    case oldestFirst

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .newestFirst: "Neueste zuerst"
        case .oldestFirst: "Älteste zuerst"
        }
    }
}

struct CaseListSection: Identifiable {
    /// Start of the period; unique per grouping.
    let id: Date
    let title: String
    /// Label in the side index: set on the first section of each month only,
    /// so the index stays short however many days the library spans.
    let indexLabel: String?
    var cases: [CaseEntity]
}

enum CaseListSectioner {
    /// Groups cases that are already sorted by capture time (newest first,
    /// as `CaseLibraryStore.cases` delivers them). One linear pass.
    static func sections(
        for sortedNewestFirst: [CaseEntity],
        grouping: CaseListGrouping,
        order: CaseListOrder,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [CaseListSection] {
        let ordered = order == .newestFirst ? sortedNewestFirst : Array(sortedNewestFirst.reversed())
        var result: [CaseListSection] = []
        var lastMonthStart: Date?
        for record in ordered {
            let start = calendar.dateInterval(of: grouping.component, for: record.captureTime)?.start
                ?? calendar.startOfDay(for: record.captureTime)
            if let last = result.indices.last, result[last].id == start {
                result[last].cases.append(record)
                continue
            }
            let monthStart = calendar.dateInterval(of: .month, for: record.captureTime)?.start
            let indexLabel: String? = monthStart == lastMonthStart ? nil
                : indexTitle(for: record.captureTime, now: now, calendar: calendar)
            lastMonthStart = monthStart
            result.append(CaseListSection(
                id: start,
                title: title(for: start, grouping: grouping, now: now, calendar: calendar),
                indexLabel: indexLabel,
                cases: [record]
            ))
        }
        return result
    }

    static func title(
        for start: Date,
        grouping: CaseListGrouping,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> String {
        let sameYear = calendar.isDate(start, equalTo: now, toGranularity: .year)
        switch grouping {
        case .day:
            if calendar.isDateInToday(start) { return String(localized: "Heute") }
            if calendar.isDateInYesterday(start) { return String(localized: "Gestern") }
            let style = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated)
            return sameYear ? start.formatted(style) : start.formatted(style.year())
        case .week:
            if calendar.isDate(start, equalTo: now, toGranularity: .weekOfYear) {
                return String(localized: "Diese Woche")
            }
            if let lastWeek = calendar.date(byAdding: .weekOfYear, value: -1, to: now),
               calendar.isDate(start, equalTo: lastWeek, toGranularity: .weekOfYear) {
                return String(localized: "Letzte Woche")
            }
            let week = calendar.component(.weekOfYear, from: start)
            let year = calendar.component(.yearForWeekOfYear, from: start)
            return String(localized: "KW \(week) · \(String(year))")
        case .month:
            return start.formatted(.dateTime.month(.wide).year())
        }
    }

    private static func indexTitle(for date: Date, now: Date, calendar: Calendar) -> String {
        let month = date.formatted(.dateTime.month(.abbreviated))
        guard !calendar.isDate(date, equalTo: now, toGranularity: .year) else { return month }
        return month + " " + date.formatted(.dateTime.year(.twoDigits))
    }
}

extension CaseEntity {
    /// True when the mirrored list values belong to the run that set the
    /// current status. Anything else shows no number in the list (fail-closed).
    var hasCurrentListSummary: Bool {
        status == .complete
            && summaryComputationRunID != nil
            && summaryComputationRunID == activeComputationRunID
    }

    /// Text that search matches against: title (contains date and time),
    /// status and review reason.
    func matchesSearch(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }
        let haystack = [
            title,
            captureTime.formatted(.dateTime.weekday(.wide).day().month(.wide).year()),
            String(localized: status.title),
            reviewReason ?? ""
        ].joined(separator: " ")
        return haystack.localizedStandardContains(trimmed)
    }
}
