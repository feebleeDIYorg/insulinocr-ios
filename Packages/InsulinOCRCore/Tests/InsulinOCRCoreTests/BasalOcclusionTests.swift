import XCTest
@testable import InsulinOCRCore

/// Glucose markers drawn over the basal stroke: a hidden stretch is bridged
/// only where the visible path fixes its value.
final class BasalOcclusionTests: XCTestCase {
    // Wide enough that the 3 % cap (30 columns) admits the test gaps.
    private let width = 1_000, height = 200
    // 0.6 of the height is 4 U/h, 0.3 is 7 U/h.
    private let rate = OCRAxisCalibration(kind: .basalRate, source: .numericAxisAnchors,
        slope: -10, intercept: 10, maximumResidual: 0, anchors: [])
    private let time = OCRAxisCalibration(kind: .time, source: .multipleOCRAnchors,
        slope: 60, intercept: 0, maximumResidual: 0, anchors: [])

    private struct Canvas {
        let width: Int, height: Int
        var rgba: [UInt8]
        init(width: Int, height: Int) {
            self.width = width; self.height = height
            rgba = [UInt8](repeating: 255, count: width * height * 4)
        }
        mutating func fill(x: Range<Int>, y: ClosedRange<Int>, _ color: (UInt8, UInt8, UInt8)) {
            for row in y { for column in x {
                let index = (row * width + column) * 4
                rgba[index] = color.0; rgba[index + 1] = color.1; rgba[index + 2] = color.2
            } }
        }
        /// A nine-pixel CamAPS stroke whose lower contour is the ordinate.
        mutating func stroke(x: Range<Int>, ordinate: Int) { fill(x: x, y: (ordinate - 8)...ordinate, (10, 80, 220)) }
        mutating func marker(x: Range<Int>, y: ClosedRange<Int>) { fill(x: x, y: y, (0, 0, 0)) }
        var image: OCRPixelImage { .init(width: width, height: height, rgba: rgba) }
    }

    private func rect(x: Range<Int>, y: ClosedRange<Int>) -> OCRNormalizedRect {
        OCRNormalizedRect(x: Double(x.lowerBound) / Double(width), y: Double(y.lowerBound) / Double(height),
            width: Double(x.count) / Double(width), height: Double(y.count) / Double(height))
    }

    private func extract(_ canvas: Canvas, occluders: [OCRNormalizedRect]) -> OCRBasalExtraction {
        OCRBasalPathExtractor.extract(image: canvas.image,
            plotFrame: .init(x: 0, y: 0, width: 1, height: 1), excludedRects: [],
            timeline: .init(calibration: time, referenceX: 1, referenceDate: Date(timeIntervalSince1970: 10_000)),
            rateCalibration: rate, occludingRects: occluders)
    }

    func testPlateauUnderMarkerIsBridgedAtItsVisibleLevel() throws {
        var canvas = Canvas(width: width, height: height)
        canvas.stroke(x: 0..<width, ordinate: 120)
        let dot = (x: 190..<210, y: 105...127)
        canvas.marker(x: dot.x, y: dot.y)

        let unaware = extract(canvas, occluders: [])
        XCTAssertEqual(unaware.pathCoverage, 0.98, accuracy: 1e-9)
        XCTAssertEqual(unaware.steps.count, 2)

        let result = extract(canvas, occluders: [rect(x: dot.x, y: dot.y)])
        XCTAssertEqual(result.pathCoverage, 1, accuracy: 1e-9)
        XCTAssertEqual(result.occludedColumnCount, 20)
        let step = try XCTUnwrap(result.steps.first)
        XCTAssertEqual(result.steps.count, 1)
        XCTAssertEqual(try XCTUnwrap(step.rateUnitsPerHour), 4, accuracy: 1e-9)
        XCTAssertTrue(step.provenance.note?.contains("glucose marker") == true)
    }

    func testPlateauUnderMarkerEndsAtVisibleStepStroke() throws {
        var canvas = Canvas(width: width, height: height)
        canvas.stroke(x: 0..<200, ordinate: 60)
        canvas.fill(x: 200..<205, y: 52...120, (10, 80, 220))
        canvas.stroke(x: 200..<width, ordinate: 120)
        // A target-range line crosses the descent and cuts it by two pixels.
        canvas.fill(x: 0..<width, y: 90...91, (150, 150, 150))
        // The marker hides the end of the upper plateau; the descent stays visible.
        let dot = (x: 186..<200, y: 48...68)
        canvas.marker(x: dot.x, y: dot.y)

        let result = extract(canvas, occluders: [rect(x: dot.x, y: dot.y)])
        XCTAssertEqual(result.pathCoverage, 1, accuracy: 1e-9)
        XCTAssertEqual(result.occludedColumnCount, 14)
        XCTAssertEqual(result.steps.count, 2)
        XCTAssertEqual(try XCTUnwrap(result.steps[0].rateUnitsPerHour), 7, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(result.steps[1].rateUnitsPerHour), 4, accuracy: 1e-9)
        XCTAssertEqual(result.steps[0].endDate, result.steps[1].startDate)
    }

    func testStepHiddenUnderMarkerStaysAGap() {
        var canvas = Canvas(width: width, height: height)
        canvas.stroke(x: 0..<200, ordinate: 60)
        canvas.fill(x: 198..<202, y: 52...120, (10, 80, 220))
        canvas.stroke(x: 200..<width, ordinate: 120)
        // A tall marker hides both plateau ends and the step between them.
        let marker = (x: 190..<210, y: 45...130)
        canvas.marker(x: marker.x, y: marker.y)

        let result = extract(canvas, occluders: [rect(x: marker.x, y: marker.y)])
        XCTAssertEqual(result.occludedColumnCount, 0)
        XCTAssertLessThan(result.pathCoverage, 0.99)
        XCTAssertEqual(result.steps.count, 2)
        XCTAssertLessThan(result.steps[0].endDate, result.steps[1].startDate)
    }

    func testGapBesideMarkerIsNotBridged() {
        var canvas = Canvas(width: width, height: height)
        canvas.stroke(x: 0..<190, ordinate: 120)
        canvas.stroke(x: 210..<width, ordinate: 120)
        // The marker sits elsewhere on the path: the gap is missing, not hidden.
        let result = extract(canvas, occluders: [rect(x: 300..<320, y: 105...127)])
        XCTAssertEqual(result.occludedColumnCount, 0)
        XCTAssertEqual(result.pathCoverage, 0.98, accuracy: 1e-9)
    }

    func testOnlyAStrokeWidthAtTheLeftBorderIsIgnored() {
        // max(2, height / 120) = 2 columns of border are not missing history.
        for (start, expected) in [(2, 1.0), (5, 995.0 / 1_000.0)] {
            var canvas = Canvas(width: width, height: height)
            canvas.stroke(x: start..<width, ordinate: 120)
            XCTAssertEqual(extract(canvas, occluders: []).pathCoverage, expected, accuracy: 1e-9)
        }
    }

    func testBridgingIsCappedAndAllOrNothing() {
        var path: [Double?] = [10, nil, nil, nil, nil, 10, nil, nil, 10]
        let wide = OCRPixelRect(x: 0, y: 0, width: 9, height: 20)
        XCTAssertTrue(OCRBasalPathExtractor.bridgeOccludedGaps(in: &path,
            strokeSpan: Array(repeating: 1, count: 9), occluders: [wide], maximumColumns: 5).isEmpty)
        XCTAssertEqual(path.compactMap { $0 }.count, 3)
        let bridged = OCRBasalPathExtractor.bridgeOccludedGaps(in: &path,
            strokeSpan: Array(repeating: 1, count: 9), occluders: [wide], maximumColumns: 6)
        XCTAssertEqual(bridged, Set([1, 2, 3, 4, 6, 7]))
        XCTAssertEqual(path, Array(repeating: Double?(10), count: 9))
    }
}
