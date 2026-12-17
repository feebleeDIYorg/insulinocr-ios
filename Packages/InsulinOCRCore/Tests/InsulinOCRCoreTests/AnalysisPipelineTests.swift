import CoreGraphics
import XCTest
@testable import InsulinOCRCore

final class AnalysisPipelineTests: XCTestCase {
    func testBasalZeroAcceptsRoundingNoiseButRejectsNegativeCalibration() throws {
        let width = 200, height = 100
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for x in 0..<width {
            for y in 80...88 {
                let index = (y * width + x) * 4
                pixels[index] = 10; pixels[index + 1] = 80; pixels[index + 2] = 220
            }
        }
        let time = OCRAxisCalibration(kind: .time, source: .multipleOCRAnchors,
            slope: 60, intercept: 0, maximumResidual: 0, anchors: [])
        // One pixel is 0.1 U/h here: a plateau one pixel above zero is zero,
        // two pixels above is a rate.
        for (rows, expected) in [(80...87, 0.0), (80...86, 0.2)] {
            var raised = [UInt8](repeating: 255, count: width * height * 4)
            for x in 0..<width {
                for y in rows {
                    let index = (y * width + x) * 4
                    raised[index] = 10; raised[index + 1] = 80; raised[index + 2] = 220
                }
            }
            let result = OCRBasalPathExtractor.extract(
                image: .init(width: width, height: height, rgba: raised),
                plotFrame: .init(x: 0, y: 0, width: 1, height: 1), excludedRects: [],
                timeline: .init(calibration: time, referenceX: 1,
                    referenceDate: Date(timeIntervalSince1970: 10_000)),
                rateCalibration: OCRAxisCalibration(kind: .basalRate, source: .numericAxisAnchors,
                    slope: -10, intercept: 8.8, maximumResidual: 0, anchors: []))
            XCTAssertEqual(try XCTUnwrap(result.steps.first?.rateUnitsPerHour), expected, accuracy: 1e-9)
        }
        for offset in [5e-15, 0.01] {
            let calibration = OCRAxisCalibration(kind: .basalRate, source: .numericAxisAnchors,
                slope: -10, intercept: 8.8 - offset, maximumResidual: 0, anchors: [])
            let result = OCRBasalPathExtractor.extract(
                image: .init(width: width, height: height, rgba: pixels),
                plotFrame: .init(x: 0, y: 0, width: 1, height: 1), excludedRects: [],
                timeline: .init(calibration: time, referenceX: 1,
                    referenceDate: Date(timeIntervalSince1970: 10_000)),
                rateCalibration: calibration)
            let step = try XCTUnwrap(result.steps.first)
            if offset < 1e-9 {
                XCTAssertEqual(step.rateUnitsPerHour, 0)
            } else {
                XCTAssertNil(step.rateUnitsPerHour)
            }
        }
    }

    func testThickBasalStepDoesNotCreateIntermediateDeliveryRate() {
        let width = 200, height = 100
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        func blue(_ x: Int, _ y: Int) {
            let index = (y * width + x) * 4
            pixels[index] = 10; pixels[index + 1] = 80; pixels[index + 2] = 220
        }
        // Nine-pixel CamAPS-style strokes end at the logical y=60 and y=20
        // ordinates. Reading their centres invents a +0.4 U/h offset here.
        for x in 0..<width {
            let ordinate = x < 100 ? 60 : 20
            for y in (ordinate - 8)...ordinate { blue(x, y) }
        }
        for x in 98...102 { for y in 12...60 { blue(x, y) } }
        let time = OCRAxisCalibration(kind: .time, source: .multipleOCRAnchors,
            slope: 60, intercept: 0, maximumResidual: 0, anchors: [])
        let rate = OCRAxisCalibration(kind: .basalRate, source: .numericAxisAnchors,
            slope: -10, intercept: 10, maximumResidual: 0, anchors: [])
        let result = OCRBasalPathExtractor.extract(
            image: .init(width: width, height: height, rgba: pixels),
            plotFrame: .init(x: 0, y: 0, width: 1, height: 1), excludedRects: [],
            timeline: .init(calibration: time, referenceX: 1, referenceDate: Date(timeIntervalSince1970: 10_000)),
            rateCalibration: rate)
        XCTAssertEqual(result.pathCoverage, 1, accuracy: 1e-9)
        XCTAssertEqual(result.steps.count, 2)
        XCTAssertEqual(result.steps.map(\.rateUnitsPerHour), [4, 8])
        XCTAssertEqual(result.steps[0].endDate, result.steps[1].startDate)
        var incomplete: [Double?] = [nil, 40, 40, 20]
        OCRBasalPathExtractor.resolveVerticalTransitions(in: &incomplete,
            verticalStroke: [false, true, true, false], maximumWidth: 10)
        XCTAssertEqual(incomplete, [nil, 40, 40, 20])
    }

    func testTouchingHollowMarkersRemainSeparateObservedSamples() {
        let width = 1_000, height = 1_000
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for index in 0..<42 {
            let center = 12 + index * 24
            let hollow = index == 20 || index == 21
            let radius = hollow || (2...13).contains(index) ? 13 : 8
            for y in (500 - radius)...(500 + radius) {
                for x in max(0, center - radius)...min(width - 1, center + radius) {
                    let squared = (x - center) * (x - center) + (y - 500) * (y - 500)
                    if squared <= radius * radius && (!hollow || squared >= 121) {
                        for channel in 0..<3 { pixels[(y * width + x) * 4 + channel] = 0 }
                    }
                }
            }
        }
        let time = OCRAxisCalibration(kind: .time, source: .multipleOCRAnchors,
            slope: 1_000.0 / 24 * 5, intercept: 0, maximumResidual: 0, anchors: [])
        let glucose = OCRAxisCalibration(kind: .glucose, source: .numericAxisAnchors,
            slope: -20, intercept: 20, maximumResidual: 0, anchors: [])
        let result = OCRGlucoseExtractor.extract(
            image: .init(width: width, height: height, rgba: pixels),
            plotFrame: .init(x: 0, y: 0, width: 1, height: 1), excludedRects: [],
            timeline: .init(calibration: time, referenceX: 1, referenceDate: Date(timeIntervalSince1970: 10_000)),
            glucoseCalibration: glucose, visibleMinutes: 1_000.0 / 24 * 5)
        XCTAssertEqual(result.mode, "hybrid-local-centers")
        XCTAssertEqual(result.samples.count, 42)
        XCTAssertEqual(result.samples.filter { (0.48...0.53).contains($0.boundingBox.midX) }.count, 2)
        XCTAssertTrue(result.samples.allSatisfy { abs(($0.mmolPerLiter ?? 0) - 10) < 1e-9 })
    }

    func testOverlappingOpenMarkersOnARisingTraceAreObservedInWindowMode() {
        // Five-minute spacing below the filled-marker diameter forces window
        // mode. Readings 10-19 are open rings that overlap each other and the
        // filled trace while it rises; the last ring is cut by the right edge.
        let width = 600, height = 1_200
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let spacing = 12, radius = 11
        let count = width / spacing
        for index in 0..<count {
            let centerX = 6 + index * spacing
            let centerY = 700 - index * 6
            let open = (10...19).contains(index) || index == count - 1
            for y in (centerY - radius)...(centerY + radius) {
                for x in (centerX - radius)...(centerX + radius) where (0..<width).contains(x) {
                    let squared = (x - centerX) * (x - centerX) + (y - centerY) * (y - centerY)
                    guard squared <= radius * radius, !open || squared >= (radius - 3) * (radius - 3) else { continue }
                    for channel in 0..<3 { pixels[(y * width + x) * 4 + channel] = 0 }
                }
            }
        }
        // Open rings drawn after the filled trace keep their white interior.
        for index in 0..<count where (10...19).contains(index) || index == count - 1 {
            let centerX = 6 + index * spacing, centerY = 700 - index * 6
            for y in (centerY - radius + 4)...(centerY + radius - 4) {
                for x in (centerX - radius + 4)...(centerX + radius - 4) where (0..<width).contains(x) {
                    let squared = (x - centerX) * (x - centerX) + (y - centerY) * (y - centerY)
                    if squared < (radius - 3) * (radius - 3) {
                        for channel in 0..<3 { pixels[(y * width + x) * 4 + channel] = 255 }
                    }
                }
            }
        }
        let minutes = Double(count * 5)
        let time = OCRAxisCalibration(kind: .time, source: .multipleOCRAnchors,
            slope: minutes, intercept: 0, maximumResidual: 0, anchors: [])
        let glucose = OCRAxisCalibration(kind: .glucose, source: .numericAxisAnchors,
            slope: -20, intercept: 20, maximumResidual: 0, anchors: [])
        let result = OCRGlucoseExtractor.extract(
            image: .init(width: width, height: height, rgba: pixels),
            plotFrame: .init(x: 0, y: 0, width: 1, height: 1), excludedRects: [],
            timeline: .init(calibration: time, referenceX: 1, referenceDate: Date(timeIntervalSince1970: 100_000)),
            glucoseCalibration: glucose, visibleMinutes: minutes)
        XCTAssertEqual(result.mode, "local-window-centers")
        XCTAssertEqual(result.samples.count, count)
        for (index, sample) in result.samples.enumerated() {
            let expected = 20 - 20 * Double(700 - index * 6) / Double(height)
            XCTAssertEqual(sample.mmolPerLiter ?? 0, expected, accuracy: 0.12, "reading \(index)")
        }
    }

    func testOnlyThinEnclosedBackgroundIsFilled() {
        var mask = OCRBinaryMask(width: 60, height: 60)
        // A ring with a 6-pixel interior and a box with a 30-pixel interior.
        for x in 2...10 { mask[x, 2] = true; mask[x, 10] = true }
        for y in 2...10 { mask[2, y] = true; mask[10, y] = true }
        for x in 20...55 { mask[x, 15] = true; mask[x, 50] = true }
        for y in 15...50 { mask[20, y] = true; mask[55, y] = true }
        // An arc open to the right edge, closed above and below.
        for x in 50..<60 { mask[x, 3] = true; mask[x, 9] = true }
        for y in 3...9 { mask[50, y] = true }
        let filled = mask.fillingEnclosedHoles(maximumThickness: 12)
        XCTAssertTrue(filled[6, 6])
        XCTAssertTrue(filled[57, 6])
        XCTAssertFalse(filled[37, 32])
        XCTAssertFalse(filled[15, 30])
    }

    func testHollowGlucoseMarkerUsesFullCircleCentre() {
        let width = 1_000, height = 1_000
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 487...513 {
            for x in 487...513 {
                let distance = (x - 500) * (x - 500) + (y - 500) * (y - 500)
                if (121...169).contains(distance) {
                    for channel in 0..<3 { pixels[(y * width + x) * 4 + channel] = 0 }
                }
            }
        }
        let time = OCRAxisCalibration(kind: .time, source: .multipleOCRAnchors,
            slope: 5, intercept: 0, maximumResidual: 0, anchors: [])
        let glucose = OCRAxisCalibration(kind: .glucose, source: .numericAxisAnchors,
            slope: -20, intercept: 20, maximumResidual: 0, anchors: [])
        let result = OCRGlucoseExtractor.extract(
            image: .init(width: width, height: height, rgba: pixels),
            plotFrame: .init(x: 0, y: 0, width: 1, height: 1), excludedRects: [],
            timeline: .init(calibration: time, referenceX: 1, referenceDate: Date(timeIntervalSince1970: 10_000)),
            glucoseCalibration: glucose, visibleMinutes: 5)
        XCTAssertEqual(result.mode, "local-centers")
        XCTAssertEqual(result.samples.count, 1)
        XCTAssertEqual(result.samples.first?.mmolPerLiter ?? 0, 10, accuracy: 1e-9)
        XCTAssertEqual(result.samples.first?.boundingBox.midX ?? 0, 0.5005, accuracy: 1e-9)
    }

    func testNumericAxisAnchorsUseTickGeometryAndPreserveUnmatchedLabels() {
        let width = 1_000, height = 500
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in [100, 200] {
            for x in 190..<200 {
                for channel in 0..<3 { pixels[(y * width + x) * 4 + channel] = 180 }
            }
        }
        for x in 802..<810 {
            for channel in 0..<3 { pixels[(120 * width + x) * 4 + channel] = 180 }
        }
        let image = OCRPixelImage(width: width, height: height, rgba: pixels)
        let frame = OCRNormalizedRect(x: 0.2, y: 0.1, width: 0.6, height: 0.7)
        let anchors: [OCRNumericAnchor] = [
            .init(coordinate: 0.205, value: 4, observationID: UUID()),
            .init(coordinate: 0.404, value: 2, observationID: UUID()),
            .init(coordinate: 0.606, value: 1, observationID: UUID()),
        ]
        let aligned = OCRLayoutDetector.alignNumericAnchors(anchors, image: image, frame: frame, kind: .basalRate)
        XCTAssertEqual(aligned[0].coordinate, 0.2, accuracy: 1e-9)
        XCTAssertEqual(aligned[1].coordinate, 0.4, accuracy: 1e-9)
        XCTAssertEqual(aligned[2], anchors[2])
        XCTAssertEqual(aligned.map(\.value), anchors.map(\.value))
        XCTAssertEqual(aligned.map(\.observationID), anchors.map(\.observationID))
        let right = OCRLayoutDetector.alignNumericAnchors([
            .init(coordinate: 0.245, value: 10, observationID: nil),
        ], image: image, frame: frame, kind: .glucose)
        XCTAssertEqual(right[0].coordinate, 0.24, accuracy: 1e-9)
    }

    func testInterruptedUpperStemRequiresVisibleStubAndBluePillEvidence() {
        let width = 1_000, height = 500
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 62..<70 {
            for x in 400...402 {
                for channel in 0..<3 { bytes[(y * width + x) * 4 + channel] = 0 }
            }
        }
        let lower = OCRDetectedEventStem(kind: .unknown,
            stemRect: .init(x: 0.4, y: 0.18, width: 0.003, height: 0.06),
            pillRect: .init(x: 0.375, y: 0.135, width: 0.05, height: 0.045),
            isComplete: true, confidence: 0.9)
        let frame = OCRNormalizedRect(x: 0.1, y: 0.2, width: 0.8, height: 0.65)
        XCTAssertEqual(OCREventStemDetector.recoverStackedBolusStems([lower],
            image: .init(width: width, height: height, rgba: bytes), frame: frame).count, 1)
        for y in 48..<51 {
            for x in 390..<410 {
                let i = (y * width + x) * 4
                bytes[i] = 25; bytes[i + 1] = 143; bytes[i + 2] = 255
            }
        }
        let recovered = OCREventStemDetector.recoverStackedBolusStems([lower],
            image: .init(width: width, height: height, rgba: bytes), frame: frame)
        XCTAssertEqual(recovered.count, 2)
        XCTAssertEqual(recovered.filter { $0.kind == .bolus }.count, 1)
        XCTAssertEqual(OCREventStemDetector.recoverStackedBolusStems(recovered,
            image: .init(width: width, height: height, rgba: bytes), frame: frame).count, 2)
    }

    func testBolusStemBehindNeighbouringCarbohydratePillIsNotASecondLowerEvent() {
        let width = 1_000, height = 500
        func image(outline: Bool) -> OCRPixelImage {
            var bytes = [UInt8](repeating: 255, count: width * height * 4)
            func paint(_ xs: Range<Int>, _ ys: Range<Int>, _ rgb: (UInt8, UInt8, UInt8)) {
                for y in ys {
                    for x in xs {
                        let i = (y * width + x) * 4
                        bytes[i] = rgb.0; bytes[i + 1] = rgb.1; bytes[i + 2] = rgb.2
                    }
                }
            }
            // Carbohydrate stem under the centre of its pill base; a bolus
            // stem five pixels away passes behind that pill up to a blue pill.
            if outline { paint(370..<431, 83..<85, (199, 199, 204)) }
            paint(399..<402, 85..<130, (0, 0, 0))
            paint(404..<407, 85..<130, (0, 0, 0))
            paint(404..<407, 52..<62, (0, 0, 0))
            paint(395..<415, 36..<41, (25, 143, 255))
            return .init(width: width, height: height, rgba: bytes)
        }
        let frame = OCRNormalizedRect(x: 0.1, y: 0.2, width: 0.8, height: 0.65)
        let stems = OCREventStemDetector.detect(image: image(outline: true), plotFrame: frame)
        XCTAssertEqual(stems.count, 2)
        XCTAssertEqual(stems.first?.stemRect.midX ?? 0, 0.4005, accuracy: 1e-9)
        XCTAssertEqual(stems.first?.stemRect.minY ?? 0, 0.17, accuracy: 1e-9)
        // The carbohydrate pill crop is not split at the neighbouring stem.
        XCTAssertGreaterThan(stems.first?.pillRect.width ?? 0, 0.05)
        XCTAssertEqual(stems.last?.kind, .bolus)
        XCTAssertEqual(stems.last?.stemRect.midX ?? 0, 0.4055, accuracy: 1e-9)
        XCTAssertEqual(stems.last?.stemRect.minY ?? 0, 0.104, accuracy: 1e-9)
        // Without a measurable pill outline the ownership stays undecided
        // and every geometric stem is kept.
        XCTAssertEqual(OCREventStemDetector.detect(image: image(outline: false), plotFrame: frame).count, 3)
    }

    func testBolusStemBehindAnEarlierFrontPillIsNotASecondLowerEvent() {
        let width = 1_000, height = 500
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        func set(_ x: Int, _ y: Int, _ rgb: (UInt8, UInt8, UInt8)) {
            let i = (y * width + x) * 4
            bytes[i] = rgb.0; bytes[i + 1] = rgb.1; bytes[i + 2] = rgb.2
        }
        func pill(left: Int, right: Int) {
            let top = 60.0, bottom = 85.0, radius = (bottom - top) / 2, centreY = (top + bottom) / 2
            for y in 58..<87 {
                for x in (left - 2)...(right + 2) {
                    let px = Double(x) + 0.5, py = Double(y) + 0.5
                    let nearestX = min(max(px, Double(left) + radius), Double(right + 1) - radius)
                    let distance = ((px - nearestX) * (px - nearestX)
                        + (py - centreY) * (py - centreY)).squareRoot() - radius
                    if distance <= 0 { let v: UInt8 = distance >= -2 ? 199 : 255; set(x, y, (v, v, v)) }
                }
            }
        }
        func lowerStem(_ x: Int) { for y in 85..<130 { for dx in 0..<3 { set(x + dx, y, (0, 0, 0)) } } }
        func bolus(_ x: Int) {
            for y in 85..<130 { for dx in 0..<3 { set(x + dx, y, (0, 0, 0)) } }
            for y in 45..<58 { for dx in 0..<3 { set(x + dx, y, (0, 0, 0)) } }
            for y in 36..<41 { for dx in -10..<10 { set(x + 1 + dx, y, (25, 143, 255)) } }
        }
        // As in a reference screenshot, painted in time order: carbohydrates
        // at 400, a bolus at 408, carbohydrates at 440 in front of the first
        // pill, then a bolus at 448 whose stem runs down behind that front pill.
        pill(left: 360, right: 440); lowerStem(399)
        bolus(407)
        pill(left: 400, right: 480); lowerStem(439)
        bolus(447)
        let frame = OCRNormalizedRect(x: 0.1, y: 0.2, width: 0.8, height: 0.65)
        let stems = OCREventStemDetector.detect(
            image: .init(width: width, height: height, rgba: bytes), plotFrame: frame)
        let lower = stems.filter { $0.kind == .carbohydrates }.map { Int(($0.stemRect.midX * 1_000).rounded()) }
        let upper = stems.filter { $0.kind == .bolus }.map { Int(($0.stemRect.midX * 1_000).rounded()) }
        XCTAssertEqual(upper, [409, 449])
        // 449 is dropped: a carbohydrate pill of that later bolus would cover
        // the front pill. 409 stays: a pill of its own could lie beneath.
        XCTAssertEqual(lower, [401, 409, 441])
    }

    func testNeutralStemKindFollowsItsLabelRow() {
        let width = 1_000, height = 500
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        func stem(_ xs: Range<Int>, top: Int) {
            for y in top..<130 {
                for x in xs {
                    let i = (y * width + x) * 4
                    bytes[i] = 0; bytes[i + 1] = 0; bytes[i + 2] = 0
                }
            }
        }
        // Black stems as CamAPS draws them: one ends in the lower label row,
        // one continues to the upper row.
        stem(300..<303, top: 85)
        stem(600..<603, top: 55)
        let frame = OCRNormalizedRect(x: 0.1, y: 0.2, width: 0.8, height: 0.65)
        let stems = OCREventStemDetector.detect(
            image: .init(width: width, height: height, rgba: bytes), plotFrame: frame)
        XCTAssertEqual(stems.map(\.kind), [.carbohydrates, .bolus])
        XCTAssertEqual(OCREventStemDetector.labelRowKind(stemTop: 0.161, frame: frame), .carbohydrates)
        XCTAssertEqual(OCREventStemDetector.labelRowKind(stemTop: 0.159, frame: frame), .bolus)
    }

    func testPillOutlineIsMeasuredOnlyWhenClosed() throws {
        let width = 1_000, height = 500
        func image(rightEnd: Bool, paperBeyond: Bool = true) -> OCRPixelImage {
            var bytes = [UInt8](repeating: 255, count: width * height * 4)
            func paint(_ xs: Range<Int>, _ ys: Range<Int>, _ rgb: (UInt8, UInt8, UInt8)) {
                for y in ys {
                    for x in xs {
                        let i = (y * width + x) * 4
                        bytes[i] = rgb.0; bytes[i + 1] = rgb.1; bytes[i + 2] = rgb.2
                    }
                }
            }
            let outline: (UInt8, UInt8, UInt8) = (199, 199, 204)
            paint(380..<421, 83..<85, outline)
            paint(380..<421, 60..<62, outline)
            paint(368..<370, 62..<83, outline)
            if rightEnd { paint(431..<433, 62..<83, outline) }
            if !paperBeyond { paint(433..<445, 55..<90, (150, 150, 150)) }
            paint(399..<402, 85..<130, (0, 0, 0))
            return .init(width: width, height: height, rgba: bytes)
        }
        let frame = OCRNormalizedRect(x: 0.1, y: 0.2, width: 0.8, height: 0.65)
        let closed = image(rightEnd: true)
        let stem = try XCTUnwrap(OCREventStemDetector.detect(image: closed, plotFrame: frame).first)
        let rect = try XCTUnwrap(OCREventStemDetector.closedPillRect(above: stem, image: closed))
        XCTAssertEqual(rect.minX, 0.368, accuracy: 1e-9)
        XCTAssertEqual(rect.maxX, 0.433, accuracy: 1e-9)
        XCTAssertEqual(rect.minY, 0.12, accuracy: 1e-9)
        // A missing end arc, or anything but paper beyond it, is no proof.
        XCTAssertNil(OCREventStemDetector.closedPillRect(above: stem, image: image(rightEnd: false)))
        XCTAssertNil(OCREventStemDetector.closedPillRect(
            above: stem, image: image(rightEnd: true, paperBeyond: false)))
    }

    func testPillCutAtThePlotsLeftBorderIsNeverMeasured() throws {
        let width = 1_000, height = 500
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        func set(_ x: Int, _ y: Int, _ value: UInt8) {
            for channel in 0..<3 { bytes[(y * width + x) * 4 + channel] = value }
        }
        func pill(left: Int, right: Int, visibleFrom: Int = 0) {
            let top = 60.0, bottom = 85.0, radius = (bottom - top) / 2, centreY = (top + bottom) / 2
            for y in 58..<87 {
                for x in max(visibleFrom, left - 2)...(right + 2) {
                    let px = Double(x) + 0.5, py = Double(y) + 0.5
                    let nearestX = min(max(px, Double(left) + radius), Double(right + 1) - radius)
                    let distance = ((px - nearestX) * (px - nearestX)
                        + (py - centreY) * (py - centreY)).squareRoot() - radius
                    if distance <= 0 { set(x, y, distance >= -2 ? 199 : 255) }
                }
            }
        }
        func stem(_ xs: Range<Int>) {
            for y in 85..<130 { for x in xs { set(x, y, 0) } }
        }
        // CamAPS scrolls the chart under a fixed axis: the pill of an event
        // just after the left border loses its left end, and with it the
        // leading digit of its label. A pill well inside stays closed.
        pill(left: 70, right: 150, visibleFrom: 100); stem(109..<112)
        pill(left: 600, right: 680); stem(639..<642)
        let image = OCRPixelImage(width: width, height: height, rgba: bytes)
        let frame = OCRNormalizedRect(x: 0.1, y: 0.2, width: 0.8, height: 0.65)
        let stems = OCREventStemDetector.detect(image: image, plotFrame: frame)
        XCTAssertEqual(stems.count, 2)
        XCTAssertTrue(OCREventStemDetector.pillMayBeCut(stems[0], plotMinX: frame.minX, dataRightEdgeX: 0.85))
        XCTAssertNil(OCREventStemDetector.closedPillPixelRect(above: stems[0], image: image))
        XCTAssertFalse(OCREventStemDetector.pillMayBeCut(stems[1], plotMinX: frame.minX, dataRightEdgeX: 0.85))
        XCTAssertNotNil(OCREventStemDetector.closedPillPixelRect(above: stems[1], image: image))
        // The capture boundary cuts on the right in the same way.
        XCTAssertTrue(OCREventStemDetector.pillMayBeCut(stems[1], plotMinX: frame.minX, dataRightEdgeX: 0.66))
    }

    func testFrontPillOfAnOverlappingPairIsMeasuredAndTheHiddenOneIsNot() throws {
        let width = 1_000, height = 500
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        func set(_ x: Int, _ y: Int, _ value: UInt8) {
            for channel in 0..<3 { bytes[(y * width + x) * 4 + channel] = value }
        }
        // A stadium with a two-pixel outline; painting it covers what is behind.
        func pill(left: Int, right: Int) {
            let top = 60.0, bottom = 85.0, radius = (bottom - top) / 2, centreY = (top + bottom) / 2
            for y in 58..<87 {
                for x in (left - 2)...(right + 2) {
                    let px = Double(x) + 0.5, py = Double(y) + 0.5
                    let nearestX = min(max(px, Double(left) + radius), Double(right + 1) - radius)
                    let distance = ((px - nearestX) * (px - nearestX)
                        + (py - centreY) * (py - centreY)).squareRoot() - radius
                    if distance <= 0 { set(x, y, distance >= -2 ? 199 : 255) }
                }
            }
        }
        func stem(_ xs: Range<Int>) {
            for y in 85..<130 { for x in xs { set(x, y, 0) } }
        }
        // Painted in time order: the later pill covers the right end of the earlier one.
        pill(left: 360, right: 440); stem(399..<402)
        pill(left: 415, right: 485); stem(449..<452)
        pill(left: 600, right: 680); stem(639..<642)
        let image = OCRPixelImage(width: width, height: height, rgba: bytes)
        let frame = OCRNormalizedRect(x: 0.1, y: 0.2, width: 0.8, height: 0.65)
        let stems = OCREventStemDetector.detect(image: image, plotFrame: frame)
        XCTAssertEqual(stems.count, 3)
        XCTAssertNil(OCREventStemDetector.closedPillPixelRect(above: stems[0], image: image))
        let front = try XCTUnwrap(OCREventStemDetector.closedPillPixelRect(above: stems[1], image: image))
        XCTAssertLessThanOrEqual(abs(front.x - 415), 1)
        XCTAssertLessThanOrEqual(abs(front.maxX - 486), 1)
        let alone = try XCTUnwrap(OCREventStemDetector.closedPillPixelRect(above: stems[2], image: image))
        XCTAssertLessThanOrEqual(abs(alone.x - 600), 1)
        XCTAssertLessThanOrEqual(abs(alone.maxX - 681), 1)
        // The readable region keeps clear of the arcs, where a neighbour's glyphs can intrude.
        let label = OCREventStemDetector.labelRegion(of: front)
        XCTAssertGreaterThan(label.x, front.x + 3)
        XCTAssertLessThan(label.maxX, front.maxX - 3)
        // Readings may overshoot that crop but must stay clear of the arcs.
        let evidence = OCREventStemDetector.labelEvidenceRegion(of: front)
        XCTAssertLessThan(evidence.x, label.x)
        XCTAssertGreaterThan(evidence.maxX, label.maxX)
        XCTAssertGreaterThanOrEqual(evidence.x, front.x + front.height / 10)
        XCTAssertLessThanOrEqual(evidence.maxX, front.maxX - front.height / 10)
        // The reference case: a 51-pixel front pill at 1849, whose "2.4 IE"
        // reading was boxed from 1858 while the label crop started at 1859.
        let reference = OCRPixelRect(x: 1_849, y: 97, width: 125, height: 51)
        XCTAssertEqual(OCREventStemDetector.labelRegion(of: reference).x, 1_859)
        XCTAssertEqual(OCREventStemDetector.labelEvidenceRegion(of: reference).x, 1_855)
        XCTAssertTrue(OCREventStemDetector.hasCompetingNeighbour(stems[1], among: stems))
    }

    func testLabelGlyphShapeIsMeasuredFromInk() throws {
        let width = 1_000, height = 500
        // Glyphs as (ink width, gap after) in pixels; the pill is 24 pixels high.
        func image(_ glyphs: [(Int, Int)], from start: Int, blue: Bool = false) -> OCRPixelImage {
            var bytes = [UInt8](repeating: 255, count: width * height * 4)
            func paint(_ xs: Range<Int>, _ ys: Range<Int>, _ rgb: (UInt8, UInt8, UInt8)) {
                for y in ys {
                    for x in xs {
                        let i = (y * width + x) * 4
                        bytes[i] = rgb.0; bytes[i + 1] = rgb.1; bytes[i + 2] = rgb.2
                    }
                }
            }
            let outline: (UInt8, UInt8, UInt8) = (199, 199, 204)
            paint(380..<421, 83..<85, outline)
            paint(380..<421, 60..<62, outline)
            paint(368..<370, 62..<83, outline)
            paint(431..<433, 62..<83, outline)
            paint(399..<402, 85..<130, (0, 0, 0))
            var x = start
            for (ink, gap) in glyphs {
                paint(x..<(x + ink), 66..<79, blue ? (25, 143, 255) : (0, 0, 0))
                x += ink + gap
            }
            return .init(width: width, height: height, rgba: bytes)
        }
        let frame = OCRNormalizedRect(x: 0.1, y: 0.2, width: 0.8, height: 0.65)
        func shape(_ image: OCRPixelImage) throws -> OCRLabelGlyphShape? {
            let stem = try XCTUnwrap(OCREventStemDetector.detect(image: image, plotFrame: frame).first)
            return OCREventStemDetector.labelGlyphShape(above: stem, image: image)
        }
        // "46 g": two digits, a space, one wide unit glyph.
        XCTAssertEqual(try shape(image([(8, 2), (8, 7), (8, 0)], from: 380)),
            OCRLabelGlyphShape(digits: 2, separators: 0, unit: .carbohydrates))
        // "4.8 IE" in blue: digit, point, digit, space, narrow and wide unit glyph.
        XCTAssertEqual(try shape(image([(8, 2), (2, 2), (8, 7), (2, 3), (8, 0)], from: 376, blue: true)),
            OCRLabelGlyphShape(digits: 2, separators: 1, unit: .bolus))
        // No unit, two spaces, or a glyph too wide to be one character: no shape.
        XCTAssertNil(try shape(image([(8, 2), (8, 0)], from: 380)))
        XCTAssertNil(try shape(image([(8, 7), (8, 7), (8, 0)], from: 376)))
        XCTAssertNil(try shape(image([(18, 7), (8, 0)], from: 380)))
        let carbs = OCRLabelGlyphShape(digits: 2, separators: 0, unit: .carbohydrates)
        XCTAssertTrue(carbs.confirms(bareNumber: " 46 ", kind: .carbohydrates))
        XCTAssertFalse(carbs.confirms(bareNumber: "4", kind: .carbohydrates))
        XCTAssertFalse(carbs.confirms(bareNumber: "4.6", kind: .carbohydrates))
        XCTAssertFalse(carbs.confirms(bareNumber: "46", kind: .bolus))
    }

    func testOnlySameRowNeighboursCompeteForPillPixels() {
        func stem(x: Double, top: Double) -> OCRDetectedEventStem {
            .init(kind: .unknown, stemRect: .init(x: x, y: top, width: 0.002, height: 0.2 - top),
                pillRect: .init(x: x - 0.03, y: top - 0.045, width: 0.06, height: 0.045),
                isComplete: true, confidence: 1)
        }
        let lower = stem(x: 0.40, top: 0.17), near = stem(x: 0.42, top: 0.17)
        let stacked = stem(x: 0.42, top: 0.11), far = stem(x: 0.60, top: 0.17)
        XCTAssertTrue(OCREventStemDetector.hasCompetingNeighbour(lower, among: [lower, near, far]))
        XCTAssertFalse(OCREventStemDetector.hasCompetingNeighbour(lower, among: [lower, stacked, far]))
        XCTAssertFalse(OCREventStemDetector.hasCompetingNeighbour(far, among: [lower, near, far]))
    }

    func testBasalBlueExcludesPurpleInterfaceHighlight() {
        XCTAssertTrue(OCRPixelColor(red: 25, green: 143, blue: 255, alpha: 255).isTherapyBlue)
        XCTAssertFalse(OCRPixelColor(red: 190, green: 185, blue: 255, alpha: 255).isTherapyBlue)
        XCTAssertFalse(OCRPixelColor(red: 216, green: 216, blue: 217, alpha: 255).isTherapyBlue)
    }

    func testChartAxisIgnoresProtrudingTicksAndFuturePanelExcludesProjection() throws {
        let width = 1_000, height = 500
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        func grey(_ x: Int, _ y: Int, _ value: UInt8) {
            for channel in 0..<3 { bytes[(y * width + x) * 4 + channel] = value }
        }
        for x in 100..<900 { grey(x, 240, 150) }
        for x in 110..<900 { grey(x, 420, 150) }
        for y in 100...420 { grey(110, y, 150) }
        for y in 100..<420 {
            for x in 800..<890 {
                grey(x, y, 211)
                bytes[(y * width + x) * 4 + 2] = 180
            }
            for x in 850...852 { grey(x, y, 150) }
        }
        let image = OCRPixelImage(width: width, height: height, rgba: bytes)
        let frame = try OCRLayoutDetector.detectPlotFrame(image: image)
        XCTAssertEqual(frame.minX, 0.11, accuracy: 1e-9)
        XCTAssertEqual(frame.minY, 0.2, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(OCRLayoutDetector.futurePanelBoundary(image: image, frame: frame)), 0.8, accuracy: 1e-9)
        for y in 100..<420 {
            for x in 800..<890 where bytes[(y * width + x) * 4] == 211 {
                bytes[(y * width + x) * 4 + 1] = 180
                bytes[(y * width + x) * 4 + 2] = 180
            }
        }
        let redPanel = OCRPixelImage(width: width, height: height, rgba: bytes)
        XCTAssertEqual(try XCTUnwrap(OCRLayoutDetector.futurePanelBoundary(image: redPanel, frame: frame)), 0.8, accuracy: 1e-9)
        for y in 100..<420 {
            for x in 800..<890 { grey(x, y, y < 250 ? 255 : 211) }
        }
        let noFuture = OCRPixelImage(width: width, height: height, rgba: bytes)
        XCTAssertNil(OCRLayoutDetector.futurePanelBoundary(image: noFuture, frame: frame))
    }

    func testNarrowFuturePanelUsesDisplayScaleAndDoesNotMergeGridlinesIntoPanelEvidence() throws {
        let width = 1_000, height = 500
        let frame = OCRNormalizedRect(x: 0.1, y: 0.2, width: 0.8, height: 0.6)
        func image(columns: [Range<Int>], gridline: Range<Int>? = nil) -> OCRPixelImage {
            var bytes = [UInt8](repeating: 255, count: width * height * 4)
            for y in 100..<400 {
                for range in columns {
                    for x in range {
                        let value: UInt8 = gridline?.contains(x) == true ? 150 : 211
                        for channel in 0..<3 { bytes[(y * width + x) * 4 + channel] = value }
                    }
                }
            }
            return OCRPixelImage(width: width, height: height, rgba: bytes)
        }
        // This 16-pixel panel is narrower than 2.5% of the chart, yet has
        // independent panel evidence on both sides of its crossing gridline.
        XCTAssertEqual(try XCTUnwrap(OCRLayoutDetector.futurePanelBoundary(
            image: image(columns: [870..<886], gridline: 877..<880), frame: frame)), 0.87, accuracy: 1e-9)
        XCTAssertNil(OCRLayoutDetector.futurePanelBoundary(
            image: image(columns: [885..<888, 892..<895]), frame: frame))
        XCTAssertNil(OCRLayoutDetector.futurePanelBoundary(
            image: image(columns: [889..<895]), frame: frame))
    }

    func testContradictoryEventAmountsOrKindsRemainUnknown() {
        for texts in [["23 g", "235 g"], ["2 IE", "2 g"]] {
            let parsed = OCRTextParser.amount(
                from: texts.map { .init(text: $0, confidence: 0.9) }, expectedKind: .unknown)
            XCTAssertNil(parsed.0.value)
            XCTAssertEqual(parsed.1, .unknown)
        }
        let consistent = OCRTextParser.amount(from: [
            .init(text: "0.5 IE", confidence: 0.9),
            .init(text: "0,5 U", confidence: 0.8),
        ], expectedKind: .bolus)
        XCTAssertEqual(consistent.0.value, 0.5)
    }

    func testNeighbouringPillCropsDoNotSharePixelsOrClipDifferentRows() {
        func stem(_ x: Double, _ y: Double) -> OCRDetectedEventStem {
            .init(kind: .unknown, stemRect: .init(x: x, y: y, width: 0.002, height: 0.06),
                pillRect: .init(x: x - 0.025, y: y - 0.04, width: 0.05, height: 0.045),
                isComplete: true, confidence: 0.8)
        }
        let original = [stem(0.4, 0.18), stem(0.42, 0.18), stem(0.41, 0.12)]
        let isolated = OCREventStemDetector.isolatePillRegions(original)
        XCTAssertEqual(isolated[0].pillRect.maxX, isolated[1].pillRect.minX, accuracy: 1e-9)
        XCTAssertEqual(isolated[2].pillRect, original[2].pillRect)
        XCTAssertEqual(isolated.map(\.stemRect), original.map(\.stemRect))
    }

    func testEventStemDetectorRejectsStatusStripInsideChart() {
        let width = 1_000
        let height = 500
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 65..<130 {
            for x in 400...402 {
                for channel in 0..<3 { bytes[(y * width + x) * 4 + channel] = 0 }
            }
        }
        for y in 102..<140 {
            for x in 880...885 {
                let index = (y * width + x) * 4
                bytes[index] = 230; bytes[index + 1] = 100; bytes[index + 2] = 20
            }
        }
        let stems = OCREventStemDetector.detect(
            image: .init(width: width, height: height, rgba: bytes),
            plotFrame: .init(x: 0.1, y: 0.2, width: 0.8, height: 0.65)
        )
        XCTAssertEqual(stems.count, 1)
        XCTAssertEqual(stems.first?.stemRect.midX ?? 0, 0.4015, accuracy: 1e-9)
        XCTAssertTrue(stems.first?.isComplete == true)
    }

    func testBasalDataRangeExcludesStatusStripAndEndsAtCapture() {
        let width = 200
        let height = 100
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for x in 0..<180 {
            let index = (60 * width + x) * 4
            bytes[index] = 10; bytes[index + 1] = 80; bytes[index + 2] = 220
        }
        let capture = Date(timeIntervalSince1970: 10_000)
        let time = OCRAxisCalibration(kind: .time, source: .multipleOCRAnchors,
            slope: 120, intercept: 0, maximumResidual: 0, anchors: [])
        let result = OCRBasalPathExtractor.extract(
            image: .init(width: width, height: height, rgba: bytes),
            plotFrame: .init(x: 0, y: 0, width: 0.9, height: 1), excludedRects: [],
            timeline: .init(calibration: time, referenceX: 0.9, referenceDate: capture),
            rateCalibration: nil
        )
        XCTAssertEqual(result.pathCoverage, 1, accuracy: 1e-9)
        XCTAssertEqual(result.steps.last?.endDate, capture)
        XCTAssertTrue(result.steps.allSatisfy { $0.endDate <= capture })
    }

    func testConnectedGlucoseMarkersUseLocalCentresWithoutFillingMissingWindows() {
        let width = 240
        let height = 400
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for centerX in stride(from: 5, to: width, by: 10) where centerX < 85 || centerX > 155 {
            for y in 194...206 {
                for x in max(0, centerX - 6)...min(width - 1, centerX + 6)
                    where (x - centerX) * (x - centerX) + (y - 200) * (y - 200) <= 36 {
                    for channel in 0..<3 { bytes[(y * width + x) * 4 + channel] = 0 }
                }
            }
        }
        // A thin event-like stroke in the blank interval is not a marker.
        for y in 194...206 {
            for x in 120...121 {
                for channel in 0..<3 { bytes[(y * width + x) * 4 + channel] = 0 }
            }
        }
        let time = OCRAxisCalibration(kind: .time, source: .multipleOCRAnchors,
            slope: 120, intercept: 0, maximumResidual: 0, anchors: [])
        let glucose = OCRAxisCalibration(kind: .glucose, source: .numericAxisAnchors,
            slope: -20, intercept: 20, maximumResidual: 0, anchors: [])
        let result = OCRGlucoseExtractor.extract(
            image: OCRPixelImage(width: width, height: height, rgba: bytes),
            plotFrame: .init(x: 0, y: 0, width: 1, height: 1), excludedRects: [],
            timeline: .init(calibration: time, referenceX: 1, referenceDate: Date(timeIntervalSince1970: 10_000)),
            glucoseCalibration: glucose, visibleMinutes: 120
        )
        XCTAssertEqual(result.mode, "local-window-centers")
        XCTAssertEqual(result.samples.count, 16)
        XCTAssertTrue(result.samples.allSatisfy { abs(($0.mmolPerLiter ?? 0) - 10) < 0.05 })
        XCTAssertFalse(result.samples.contains { (0.4...0.6).contains($0.boundingBox.midX) })
    }

    func testPixelConversionPreservesTopAndBottomRows() throws {
        let bytes = Data([
            255, 0, 0, 255, 255, 0, 0, 255,
            0, 0, 255, 255, 0, 0, 255, 255,
        ])
        let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
        let image = try XCTUnwrap(CGImage(
            width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
        let pixels = try XCTUnwrap(NativeAnalysisEngine.makePixelImage(from: image))
        XCTAssertEqual(pixels[0, 0].red, 255)
        XCTAssertEqual(pixels[0, 0].blue, 0)
        XCTAssertEqual(pixels[0, 1].red, 0)
        XCTAssertEqual(pixels[0, 1].blue, 255)
    }

    func testTimeLabelAlignmentRequiresLongNeutralGridline() {
        let width = 1_000
        let height = 400
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 50..<350 {
            for x in 302...305 {
                for channel in 0..<3 { pixels[(y * width + x) * 4 + channel] = 180 }
                // Yellow chart shading tints a neutral gridline.
                pixels[(y * width + x) * 4 + 2] = 140
            }
        }
        // A trace crossing one edge must not shift the raster centre.
        for y in 100..<120 {
            for channel in 0..<3 { pixels[(y * width + 302) * 4 + channel] = 0 }
        }
        let image = OCRPixelImage(width: width, height: height, rgba: pixels)
        let anchors: [OCRTimeAnchor] = [
            .init(x: 0.3, minuteOfDay: 120, observationID: nil),
            .init(x: 0.7, minuteOfDay: 240, observationID: nil),
        ]
        let aligned = OCRLayoutDetector.alignTimeAnchors(
            anchors, image: image,
            frame: .init(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        )
        XCTAssertEqual(aligned[0].x, 0.3035, accuracy: 1e-9)
        XCTAssertEqual(aligned[1].x, anchors[1].x)
        XCTAssertEqual(aligned.map(\.minuteOfDay), anchors.map(\.minuteOfDay))
    }

    func testTimeLabelNearCaptureMarkerAlignsToGridlineNotMarker() throws {
        let width = 2_000, height = 400
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        func paint(_ columns: Range<Int>, _ value: UInt8) {
            for y in 40..<360 {
                for x in columns {
                    for channel in 0..<3 { pixels[(y * width + x) * 4 + channel] = value }
                }
            }
        }
        // Hour gridline, then a darker capture marker a few minutes later
        // inside the label's search radius, then the grey future panel.
        paint(1_400..<1_402, 195)
        paint(1_412..<1_413, 166)
        paint(1_413..<1_418, 142)
        paint(1_418..<1_419, 200)
        paint(1_419..<1_800, 216)
        let image = OCRPixelImage(width: width, height: height, rgba: pixels)
        let frame = OCRNormalizedRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        let marker = try XCTUnwrap(OCRLayoutDetector.captureMarker(image: image, frame: frame))
        let anchors: [OCRTimeAnchor] = [.init(x: 0.6995, minuteOfDay: 960, observationID: nil)]
        let snapped = OCRLayoutDetector.alignTimeAnchors(anchors, image: image, frame: frame)
        XCTAssertGreaterThan(snapped[0].x, 0.706)
        let aligned = OCRLayoutDetector.alignTimeAnchors(
            anchors, image: image, frame: frame, captureMarker: marker)
        XCTAssertEqual(aligned[0].x, 0.70025, accuracy: 1e-9)
    }

    func testTimeLabelAtFuturePanelUsesRasterInsteadOfBroadBackground() {
        let width = 1_000, height = 400
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 50..<350 {
            for x in 700..<900 {
                for channel in 0..<3 { pixels[(y * width + x) * 4 + channel] = 215 }
            }
            for x in 700...701 {
                for channel in 0..<3 { pixels[(y * width + x) * 4 + channel] = 150 }
            }
        }
        let anchors: [OCRTimeAnchor] = [
            .init(x: 0.699, minuteOfDay: 120, observationID: nil),
            .init(x: 0.895, minuteOfDay: 240, observationID: nil),
        ]
        let aligned = OCRLayoutDetector.alignTimeAnchors(anchors,
            image: .init(width: width, height: height, rgba: pixels),
            frame: .init(x: 0.1, y: 0.1, width: 0.8, height: 0.8))
        XCTAssertEqual(aligned[0].x, 0.7005, accuracy: 1e-9)
        XCTAssertEqual(aligned[1].x, anchors[1].x)
        XCTAssertEqual(aligned.map(\.minuteOfDay), anchors.map(\.minuteOfDay))
    }

    func testTargetedTimeAxisEvidenceTakesPriorityOverFullImageDuplicates() {
        let observations: [OCRRawTextObservation] = [
            .init(region: .fullImage, boundingBox: .init(x: 0.1, y: 0.8, width: 0.04, height: 0.02), candidates: [.init(text: "02:00", confidence: 0.9)]),
            .init(region: .timeAxis, boundingBox: .init(x: 0.2, y: 0.8, width: 0.04, height: 0.02), candidates: [.init(text: "02:00", confidence: 0.9)]),
            .init(region: .timeAxis, boundingBox: .init(x: 0.6, y: 0.8, width: 0.04, height: 0.02), candidates: [.init(text: "04:00", confidence: 0.9)]),
        ]
        let anchors = OCRObservationInterpreter.timeAnchors(from: observations, horizontalRange: 0...1)
        XCTAssertEqual(anchors.count, 2)
        XCTAssertEqual(anchors[0].x, 0.22, accuracy: 1e-9)
        XCTAssertEqual(anchors[1].x, 0.62, accuracy: 1e-9)
    }

    func testClockLabelClippedAtChartEdgeIsNoTimeAnchor() {
        // "00:00" cut by the chart's left edge was read as a confident "10:00".
        func label(_ text: String, x: Double) -> OCRRawTextObservation {
            .init(region: .timeAxis, boundingBox: .init(x: x, y: 0.88, width: 0.046, height: 0.03),
                candidates: [.init(text: text, confidence: 1)])
        }
        let clipped = [label("10:00", x: 0.1118), label("02:00", x: 0.249), label("04:00", x: 0.387)]
        let anchors = OCRObservationInterpreter.timeAnchors(from: clipped, horizontalRange: 0.1117...0.8883)
        XCTAssertEqual(anchors.map(\.minuteOfDay), [120, 240])
        // A complete label centred on the edge gridline starts left of the frame.
        let complete = [label("00:00", x: 0.089), label("02:00", x: 0.249)]
        XCTAssertEqual(OCRObservationInterpreter.timeAnchors(
            from: complete, horizontalRange: 0.1117...0.8883).map(\.minuteOfDay), [0, 120])
    }

    func testNearbyDuplicateClockLabelsDoNotCreateFalseDayRollover() throws {
        let calibration = try TimeAxisCalibrator.calibrate(
            anchors: [
                .init(x: 0.20, minuteOfDay: 120, observationID: nil),
                .init(x: 0.21, minuteOfDay: 120, observationID: nil),
                .init(x: 0.70, minuteOfDay: 240, observationID: nil),
                .init(x: 0.71, minuteOfDay: 240, observationID: nil),
            ],
            markerCentersX: [],
            plotRange: 0.1...0.9
        )
        XCTAssertEqual(calibration.anchors.count, 2)
        XCTAssertEqual(calibration.slope, 240, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(calibration.maximumResidual, 1)
    }

    func testTimeParserAcceptsClockLabelsOnly() {
        XCTAssertEqual(OCRTextParser.minuteOfDay(from: "23:55"), 1_435)
        XCTAssertEqual(OCRTextParser.minuteOfDay(from: "0.05"), 5)
        XCTAssertNil(OCRTextParser.minuteOfDay(from: "24:00"))
        XCTAssertNil(OCRTextParser.minuteOfDay(from: "at 12:30 now"))
    }

    func testEventAmountParserDoesNotTruncateThreeDigitCarbs() {
        let parsed = OCRTextParser.amount(
            from: [OCRTextCandidate(text: "160 g", confidence: 0.98)],
            expectedKind: .carbohydrates
        )
        XCTAssertEqual(parsed.0, .known(160))
        XCTAssertEqual(parsed.1, .carbohydrates)

        // A unit-less number counts only when the pill's ink confirms that the
        // reading accounts for every number glyph and the unit glyphs fit the kind.
        func bare(_ text: String, _ kind: OCRTherapyEventKind,
                  _ shape: OCRLabelGlyphShape?) -> OCRDetectedAmount {
            OCRTextParser.amount(from: [OCRTextCandidate(text: text, confidence: 0.99)],
                expectedKind: kind, labelShape: shape).0
        }
        let threeDigitCarbs = OCRLabelGlyphShape(digits: 3, separators: 0, unit: .carbohydrates)
        let twoDigitCarbs = OCRLabelGlyphShape(digits: 2, separators: 0, unit: .carbohydrates)
        let oneDigitCarbs = OCRLabelGlyphShape(digits: 1, separators: 0, unit: .carbohydrates)
        let decimalBolus = OCRLabelGlyphShape(digits: 2, separators: 1, unit: .bolus)
        XCTAssertEqual(bare("160", .carbohydrates, threeDigitCarbs), .known(160))
        XCTAssertEqual(bare("4.8", .bolus, decimalBolus), .known(4.8))
        XCTAssertEqual(bare("4,8", .bolus, decimalBolus), .known(4.8))
        XCTAssertEqual(bare("9", .carbohydrates, oneDigitCarbs), .known(9))
        // No measured shape, or no known kind: the unit stays required.
        XCTAssertEqual(bare("160", .carbohydrates, nil), .amountUnknown)
        XCTAssertEqual(bare("160", .unknown, threeDigitCarbs), .amountUnknown)
        // "46 g" read as "4", "4 g" read as "49", a lost decimal point and a
        // unit of the other kind do not account for the ink.
        XCTAssertEqual(bare("4", .carbohydrates, twoDigitCarbs), .amountUnknown)
        XCTAssertEqual(bare("49", .carbohydrates, oneDigitCarbs), .amountUnknown)
        XCTAssertEqual(bare("48", .bolus, decimalBolus), .amountUnknown)
        XCTAssertEqual(bare("46", .bolus, twoDigitCarbs), .amountUnknown)
        // A reading with its unit does not depend on the shape.
        XCTAssertEqual(bare("49 g", .carbohydrates, nil), .known(49))
        // Malformed or out-of-range text is still rejected.
        XCTAssertEqual(bare("23 9", .carbohydrates, twoDigitCarbs), .amountUnknown)
        XCTAssertEqual(bare("301", .carbohydrates, threeDigitCarbs), .amountUnknown)
        // A bare and a unit reading of the same pill must agree.
        let disagreeing = OCRTextParser.amount(from: [
            .init(text: "4", confidence: 0.9), .init(text: "46 g", confidence: 0.9),
        ], expectedKind: .carbohydrates, labelShape: oneDigitCarbs)
        XCTAssertEqual(disagreeing.0, .amountUnknown)
    }

    func testTimeCalibrationUnwrapsMidnight() throws {
        let calibration = try TimeAxisCalibrator.calibrate(
            anchors: [
                OCRTimeAnchor(x: 0.1, minuteOfDay: 23 * 60, observationID: nil),
                OCRTimeAnchor(x: 0.4, minuteOfDay: 0, observationID: nil),
                OCRTimeAnchor(x: 0.7, minuteOfDay: 60, observationID: nil),
            ],
            markerCentersX: [],
            plotRange: 0.1...0.7
        )
        XCTAssertEqual(calibration.source, .multipleOCRAnchors)
        XCTAssertEqual(calibration.slope, 200, accuracy: 1e-9)
        XCTAssertEqual(calibration.maximumResidual, 0, accuracy: 1e-9)
        XCTAssertEqual(calibration.value(at: 0.7) - calibration.value(at: 0.1), 120, accuracy: 1e-9)
    }

    func testSingleTimeAnchorUsesFiveMinuteMarkerSpacing() throws {
        let calibration = try TimeAxisCalibrator.calibrate(
            anchors: [OCRTimeAnchor(x: 0.4, minuteOfDay: 720, observationID: nil)],
            markerCentersX: [0.10, 0.11, 0.12, 0.13, 0.14, 0.16],
            plotRange: 0.1...0.7
        )
        XCTAssertEqual(calibration.source, .singleAnchorWithFiveMinuteSpacing)
        XCTAssertEqual(calibration.slope, 500, accuracy: 1e-9)
        XCTAssertEqual(calibration.value(at: 0.4), 720, accuracy: 1e-9)
    }

    func testSingleAnchorWithoutEnoughMarkersFailsClosed() {
        XCTAssertThrowsError(
            try TimeAxisCalibrator.calibrate(
                anchors: [OCRTimeAnchor(x: 0.4, minuteOfDay: 720, observationID: nil)],
                markerCentersX: [0.10, 0.11, 0.12],
                plotRange: 0.1...0.7
            )
        ) { error in
            guard case OCRAnalysisFailure.invalidTimeAxis = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testConnectedComponentsKeepSolidPathSeparateFromDashes() {
        var mask = OCRBinaryMask(width: 160, height: 30)
        for x in 5..<155 { mask[x, 20] = true }
        for x in stride(from: 10, to: 140, by: 15) {
            mask[x, 5] = true
            mask[x + 1, 5] = true
        }
        let components = OCRConnectedComponents.find(in: mask)
        let retained = components.filter {
            $0.pixelCount >= 100 || ($0.height >= 9 && $0.width >= 10)
        }
        XCTAssertEqual(retained.count, 1)
        XCTAssertEqual(retained[0].width, 150)
        XCTAssertEqual(components.count - retained.count, 9)
    }

    func testBasalGapReconstructionOnlyBridgesShortCompatibleGaps() {
        var path: [Double?] = [10, 10, nil, nil, 11, nil, nil, nil, 20]
        OCRBasalPathExtractor.reconstructShortGaps(in: &path, maximumGap: 2)
        XCTAssertNotNil(path[2])
        XCTAssertNotNil(path[3])
        XCTAssertNil(path[5])
        XCTAssertNil(path[6])
        XCTAssertNil(path[7])
    }

    func testBasalExtractorRemovesSmallBlueDashComponents() {
        let width = 200
        let height = 100
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        func setBlue(_ x: Int, _ y: Int) {
            let index = (y * width + x) * 4
            rgba[index] = 10
            rgba[index + 1] = 80
            rgba[index + 2] = 220
            rgba[index + 3] = 255
        }
        for x in 5..<195 { setBlue(x, 60) }
        for x in stride(from: 15, to: 180, by: 20) {
            setBlue(x, 20)
            setBlue(x + 1, 20)
        }
        let image = OCRPixelImage(width: width, height: height, rgba: rgba)
        let time = OCRAxisCalibration(
            kind: .time,
            source: .multipleOCRAnchors,
            slope: 120,
            intercept: 0,
            maximumResidual: 0,
            anchors: []
        )
        let timeline = OCRTimelineMapper(
            calibration: time,
            referenceX: 1,
            referenceDate: Date(timeIntervalSince1970: 10_000)
        )
        let rate = OCRAxisCalibration(
            kind: .basalRate,
            source: .numericAxisAnchors,
            slope: -10,
            intercept: 10,
            maximumResidual: 0,
            anchors: []
        )
        let result = OCRBasalPathExtractor.extract(
            image: image,
            plotFrame: OCRNormalizedRect(x: 0, y: 0, width: 1, height: 1),
            excludedRects: [],
            timeline: timeline,
            rateCalibration: rate
        )
        XCTAssertEqual(result.retainedComponentCount, 1)
        XCTAssertEqual(result.removedComponentCount, 9)
        XCTAssertEqual(result.pathCoverage, 0.95, accuracy: 1e-9)
        XCTAssertFalse(result.steps.isEmpty)
        XCTAssertTrue(result.steps.allSatisfy { $0.rateUnitsPerHour != nil })
    }

    func testDomainAdapterPreservesUnknownAmountsAndBlockers() throws {
        let capture = Date(timeIntervalSince1970: 50_000)
        let time = OCRAxisCalibration(
            kind: .time,
            source: .multipleOCRAnchors,
            slope: 600,
            intercept: 0,
            maximumResidual: 0,
            anchors: []
        )
        let event = OCRTherapyEvent(
            kind: .bolus,
            date: capture.addingTimeInterval(-600),
            amount: .amountUnknown,
            stemBoundingBox: OCRNormalizedRect(x: 0.8, y: 0.2, width: 0.002, height: 0.1),
            pillBoundingBox: OCRNormalizedRect(x: 0.77, y: 0.1, width: 0.06, height: 0.05),
            isCompleteStem: true,
            candidates: [OCRTextCandidate(text: "?", confidence: 0.5)],
            confidence: 0.6,
            provenance: OCRProvenance(kind: .pixelGeometry)
        )
        let result = OCRAnalysisResult(
            requestID: UUID(),
            algorithmVersion: "test",
            visionRevision: 3,
            capturedAt: capture,
            timeAxisReferenceDate: capture.addingTimeInterval(-75),
            status: .needsReview,
            layout: OCRDetectedLayout(
                profile: .camAPSFXLandscapeV1,
                plotFrame: OCRNormalizedRect(x: 0.05, y: 0.1, width: 0.9, height: 0.75),
                dataRightEdgeX: 0.95,
                estimatedVisibleHours: 9,
                confidence: 0.9
            ),
            timeCalibration: time,
            basalCalibration: nil,
            glucoseCalibration: nil,
            rawTextObservations: [],
            basalSteps: [],
            glucoseSamples: [],
            therapyEvents: [event],
            quality: OCRAnalysisQuality(
                layoutConfidence: 0.9,
                timeMaximumResidualMinutes: 0,
                basalPathCoverage: 0,
                glucoseSampleCount: 0,
                completeEventStemCount: 1,
                unknownEventAmountCount: 1,
                criticalDataComplete: false,
                timeAxisClockIsValid: false
            ),
            warnings: [],
            diagnostics: OCRDiagnosticMetadata(
                imageWidth: 1_000,
                imageHeight: 500,
                removedDashedBlueComponentCount: 0,
                retainedBasalComponentCount: 0,
                glucoseExtractionMode: "local-centers"
            )
        )
        let run = result.makeAnalysisRun(caseID: UUID())
        XCTAssertEqual(run.observations.count, 1)
        XCTAssertEqual(run.observations[0].amountState, .amountUnknown)
        XCTAssertNil(run.observations[0].amount)
        XCTAssertTrue(run.quality.blockers.contains(.unknownInsulinAmount))
        XCTAssertTrue(run.quality.blockers.contains(.invalidBasalAxis))
        XCTAssertTrue(run.quality.blockers.contains(.incompleteBasalPath))
        XCTAssertTrue(run.quality.blockers.contains(.invalidTimeAxis))
        let effective = try DefaultEffectiveDataReducer().reduce(analysisRun: run, revisions: [])
        let settings = try TherapySettings(diaMinutes: 360, insulinType: .fiasp, carbAbsorptionMinutes: 240)
        let current = DefaultActivityCalculator().snapshot(data: effective,
            settings: settings,
            date: capture)
        XCTAssertEqual(current.basalIOB, .unavailable(.invalidTimeAxis))
        XCTAssertEqual(current.bolusIOB, .unavailable(.invalidTimeAxis))
        XCTAssertEqual(current.totalIOB, .unavailable(.invalidTimeAxis))
        XCTAssertEqual(current.cob, .unavailable(.invalidTimeAxis))
        XCTAssertEqual(run.calibration.timeEnd, capture.addingTimeInterval(-75))
        let encoded = try JSONEncoder().encode(result)
        XCTAssertEqual(try JSONDecoder().decode(OCRAnalysisResult.self, from: encoded), result)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacy.removeValue(forKey: "timeAxisReferenceDate")
        var legacyQuality = try XCTUnwrap(legacy["quality"] as? [String: Any])
        legacyQuality.removeValue(forKey: "timeAxisClockIsValid")
        legacy["quality"] = legacyQuality
        let decoded = try JSONDecoder().decode(OCRAnalysisResult.self,
            from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertNil(decoded.timeAxisReferenceDate)
        XCTAssertNil(decoded.quality.timeAxisClockIsValid)
        XCTAssertEqual(decoded.capturedAt, capture)
        XCTAssertEqual(decoded.makeAnalysisRun(caseID: UUID()).calibration.timeEnd, capture)
        XCTAssertFalse(decoded.makeAnalysisRun(caseID: UUID()).quality.blockers.contains(.invalidTimeAxis))
    }
}
