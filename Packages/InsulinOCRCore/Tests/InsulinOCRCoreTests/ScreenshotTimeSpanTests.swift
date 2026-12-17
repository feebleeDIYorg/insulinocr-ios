import XCTest
@testable import InsulinOCRCore

final class ScreenshotTimeSpanTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    // The plot runs from x 0.1 to 0.9; 0.8 of width is 8 hours.
    private var calibration: AxisCalibration {
        AxisCalibration(timeStart: start, timeEnd: start.addingTimeInterval(8 * 3_600),
            plotBounds: NormalizedBoundingBox(x: 0.1, y: 0.2, width: 0.8, height: 0.6),
            timeResidualMinutes: 0)
    }

    private func observation(_ kind: ObservationKind, x: Double, width: Double, hours: Double,
                             to end: Double? = nil, provenance: ObservationProvenance = .pixelPath) -> RawObservation {
        RawObservation(kind: kind, startDate: start.addingTimeInterval(hours * 3_600),
            endDate: end.map { start.addingTimeInterval($0 * 3_600) }, amount: 1,
            unit: kind == .glucose ? .millimolesPerLiter : .unitsPerHour, amountState: .known,
            boundingBox: NormalizedBoundingBox(x: x, y: 0.7, width: width, height: 0.01),
            confidence: .init(overall: 1, geometry: 1, recognition: 1, calibration: 1),
            provenance: provenance)
    }

    func testGapBetweenBasalSegmentsMapsToTheirBoxEdges() throws {
        let observations = [
            observation(.basalRate, x: 0.1, width: 0.2, hours: 0, to: 2),
            observation(.basalRate, x: 0.5, width: 0.1, hours: 4, to: 5),
            observation(.glucose, x: 0.695, width: 0.01, hours: 6),
        ]
        let gap = DateInterval(start: start.addingTimeInterval(2 * 3_600), end: start.addingTimeInterval(4 * 3_600))
        let box = try XCTUnwrap(ScreenshotTimeSpan.box(for: gap, calibration: calibration, observations: observations))
        XCTAssertEqual(box.x, 0.3, accuracy: 1e-9)
        XCTAssertEqual(box.width, 0.2, accuracy: 1e-9)
        XCTAssertEqual(box.y, 0.2, accuracy: 1e-9)
        XCTAssertEqual(box.height, 0.6, accuracy: 1e-9)
    }

    func testClampsToThePlotAndNeedsMeasuredGeometry() throws {
        let measured = [observation(.basalRate, x: 0.1, width: 0.4, hours: 0, to: 4)]
        let late = DateInterval(start: start.addingTimeInterval(7 * 3_600), end: start.addingTimeInterval(10 * 3_600))
        let box = try XCTUnwrap(ScreenshotTimeSpan.box(for: late, calibration: calibration, observations: measured))
        XCTAssertEqual(box.x, 0.8, accuracy: 1e-9)
        XCTAssertEqual(box.x + box.width, 0.9, accuracy: 1e-9)
        // Typed-in values carry no screenshot geometry.
        let typed = [observation(.basalRate, x: 0.1, width: 0.4, hours: 0, to: 4, provenance: .userCorrection)]
        XCTAssertNil(ScreenshotTimeSpan.box(for: late, calibration: calibration, observations: typed))
        XCTAssertNil(ScreenshotTimeSpan.box(for: late, calibration: calibration, observations: []))
    }

    func testReviewWindowFollowsTheCoverageRule() {
        let window = DateInterval(start: start, end: start.addingTimeInterval(6 * 3_600))
        let observed = start.addingTimeInterval(3_600)
        // A path that starts within five minutes of the screenshot's left
        // edge is judged from its first segment: no lead-in gap.
        XCTAssertEqual(BasalReviewWindow.interval(activityWindow: window, observedStart: observed,
            firstBasalStart: observed.addingTimeInterval(200)).start, observed.addingTimeInterval(200))
        // Later than that, the whole activity window must be covered.
        XCTAssertEqual(BasalReviewWindow.interval(activityWindow: window, observedStart: observed,
            firstBasalStart: observed.addingTimeInterval(400)), window)
        XCTAssertEqual(BasalReviewWindow.interval(activityWindow: window, observedStart: observed,
            firstBasalStart: nil), window)
    }
}
