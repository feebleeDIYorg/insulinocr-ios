import Foundation
import XCTest
@testable import InsulinOCR

@MainActor
final class CaseListSectionerTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func record(_ time: Date, status: StoredCaseStatus = .complete) -> CaseEntity {
        CaseEntity(title: "Case", captureTime: time, captureTimeSource: .imageMetadata, status: status)
    }

    func testGroupsConsecutiveDaysAndLabelsOnlyFirstSectionOfEachMonthInIndex() {
        let now = date(2026, 12, 18, 18)
        let cases = [
            record(date(2026, 12, 18, 14)),
            record(date(2026, 12, 18, 9)),
            record(date(2026, 12, 17, 21)),
            record(date(2026, 12, 2)),
            record(date(2026, 11, 30)),
        ]

        let sections = CaseListSectioner.sections(
            for: cases, grouping: .day, order: .newestFirst, now: now, calendar: calendar)

        XCTAssertEqual(sections.map(\.cases.count), [2, 1, 1, 1])
        XCTAssertNotNil(sections[0].indexLabel)
        XCTAssertNil(sections[1].indexLabel)
        XCTAssertNil(sections[2].indexLabel)
        XCTAssertNotNil(sections[3].indexLabel)
    }

    func testMonthGroupingAndOldestFirstOrder() {
        let now = date(2026, 12, 18)
        let cases = [
            record(date(2026, 12, 18)),
            record(date(2026, 12, 1)),
            record(date(2026, 11, 3)),
        ]

        let sections = CaseListSectioner.sections(
            for: cases, grouping: .month, order: .oldestFirst, now: now, calendar: calendar)

        XCTAssertEqual(sections.map(\.cases.count), [1, 2])
        XCTAssertEqual(sections.first?.cases.first?.captureTime, date(2026, 11, 3))
        XCTAssertEqual(sections.last?.cases.last?.captureTime, date(2026, 12, 18))
    }

    func testFilterGroupsUnusableLayoutsWithFailures() {
        XCTAssertTrue(CaseListFilter.failed.includes(.unsupportedLayout))
        XCTAssertTrue(CaseListFilter.failed.includes(.failed))
        XCTAssertFalse(CaseListFilter.review.includes(.incomplete))
        XCTAssertTrue(CaseListFilter.all.includes(.queued))
    }

    func testListSummaryIsShownOnlyForTheActiveRunOfACompleteCase() {
        let runID = UUID()
        let entity = record(date(2026, 12, 18))
        entity.activeComputationRunID = runID
        entity.summaryComputationRunID = runID
        entity.summaryTotalIOB = 1.5
        XCTAssertTrue(entity.hasCurrentListSummary)

        entity.status = .needsReview
        XCTAssertFalse(entity.hasCurrentListSummary)

        entity.status = .complete
        entity.activeComputationRunID = UUID()
        XCTAssertFalse(entity.hasCurrentListSummary)
    }
}
