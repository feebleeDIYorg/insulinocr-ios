import XCTest
@testable import InsulinOCRCore

/// A lone axis label read as "6" or "9" is checked against its glyph: the
/// closed loop of a 6 sits low, that of a 9 high.
final class AxisLabelGlyphTests: XCTestCase {
    private let width = 40, height = 60
    private let grey: (UInt8, UInt8, UInt8) = (150, 150, 156)

    private enum Glyph { case six, nine, eight, one }

    /// Blocky digits with three-pixel strokes between rows 10 and 50.
    private func image(_ glyph: Glyph) -> OCRPixelImage {
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        func fill(_ xs: ClosedRange<Int>, _ ys: ClosedRange<Int>) {
            for y in ys { for x in xs {
                let index = (y * width + x) * 4
                rgba[index] = grey.0; rgba[index + 1] = grey.1; rgba[index + 2] = grey.2
            } }
        }
        func ring(_ top: Int, _ bottom: Int) {
            fill(10...30, top...(top + 2)); fill(10...30, (bottom - 2)...bottom)
            fill(10...12, top...bottom); fill(28...30, top...bottom)
        }
        switch glyph {
        case .six: ring(30, 50); fill(10...12, 10...30); fill(10...28, 10...12)
        case .nine: ring(10, 30); fill(28...30, 30...50); fill(12...30, 48...50)
        case .eight: ring(10, 30); ring(30, 50)
        case .one: fill(19...21, 10...50)
        }
        return OCRPixelImage(width: width, height: height, rgba: rgba)
    }

    private var box: OCRNormalizedRect {
        OCRNormalizedRect(x: 8 / Double(width), y: 8 / Double(height),
            width: 25 / Double(width), height: 45 / Double(height))
    }

    func testLoopPositionTellsSixFromNine() {
        XCTAssertEqual(OCRLayoutDetector.sixOrNine(image: image(.six), box: box), 6)
        XCTAssertEqual(OCRLayoutDetector.sixOrNine(image: image(.nine), box: box), 9)
    }

    func testGlyphWithoutASingleLowOrHighLoopIsNeither() {
        XCTAssertNil(OCRLayoutDetector.sixOrNine(image: image(.eight), box: box))
        XCTAssertNil(OCRLayoutDetector.sixOrNine(image: image(.one), box: box))
    }

    private func observation(_ text: String) -> OCRRawTextObservation {
        OCRRawTextObservation(region: .glucoseAxis, boundingBox: box,
            candidates: [OCRTextCandidate(text: text, confidence: 0.5)])
    }

    func testSixReadAsNineIsCorrected() throws {
        let misread = observation("9")
        let result = OCRLayoutDetector.verifiedSixNineAnchors(
            [OCRNumericAnchor(coordinate: 0.4, value: 9, observationID: misread.id)],
            observations: [misread], image: image(.six))
        XCTAssertEqual(result.corrected, 1)
        XCTAssertEqual(try XCTUnwrap(result.anchors.first).value, 6)
    }

    func testConfirmedReadingIsKeptAndOtherLabelsAreUntouched() {
        let nine = observation("9"), three = observation("3")
        let result = OCRLayoutDetector.verifiedSixNineAnchors(
            [OCRNumericAnchor(coordinate: 0.4, value: 9, observationID: nine.id),
             OCRNumericAnchor(coordinate: 0.6, value: 3, observationID: three.id)],
            observations: [nine, three], image: image(.nine))
        XCTAssertEqual(result.corrected, 0)
        XCTAssertEqual(result.anchors.map(\.value), [9, 3])
    }

    func testSixOrNineWithoutAReadableLoopIsDropped() {
        let unclear = observation("6")
        let result = OCRLayoutDetector.verifiedSixNineAnchors(
            [OCRNumericAnchor(coordinate: 0.4, value: 6, observationID: unclear.id)],
            observations: [unclear], image: image(.eight))
        XCTAssertTrue(result.anchors.isEmpty)
    }

    func testDisagreeingReadingsOfOneLabelLeaveItOut() throws {
        let calibration = try XCTUnwrap(NumericAxisCalibrator.calibrate(kind: .glucose, anchors: [
            OCRNumericAnchor(coordinate: 0.4, value: 6, observationID: UUID()),
            OCRNumericAnchor(coordinate: 0.4005, value: 9, observationID: UUID()),
            OCRNumericAnchor(coordinate: 0.6, value: 3, observationID: UUID()),
            OCRNumericAnchor(coordinate: 0.8, value: 0, observationID: UUID()),
        ], allowedResidual: 0.25))
        XCTAssertEqual(calibration.anchors.map(\.value), [3, 0])
    }

    func testAgreeingReadingsOfOneLabelCountOnce() throws {
        let calibration = try XCTUnwrap(NumericAxisCalibrator.calibrate(kind: .glucose, anchors: [
            OCRNumericAnchor(coordinate: 0.4, value: 6, observationID: UUID()),
            OCRNumericAnchor(coordinate: 0.4005, value: 6, observationID: UUID()),
            OCRNumericAnchor(coordinate: 0.6, value: 3, observationID: UUID()),
        ], allowedResidual: 0.25))
        XCTAssertEqual(calibration.anchors.map(\.value), [6, 3])
    }
}
