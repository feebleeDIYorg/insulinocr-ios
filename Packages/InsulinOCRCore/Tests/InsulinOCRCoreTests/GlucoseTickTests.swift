import XCTest
@testable import InsulinOCRCore

/// One tick per 1 mmol/L outside the right plot border checks the label
/// calibration independently of OCR.
final class GlucoseTickTests: XCTestCase {
    private let width = 300, height = 400
    // Pixel frame 30..<240 × 40..<360.
    private let frame = OCRNormalizedRect(x: 0.1, y: 0.1, width: 0.7, height: 0.8)

    /// Ticks every 20 px, two pixels thick: short ones 8 px long, every third
    /// one a longer labelled tick. `missing` leaves ticks out.
    private func image(ticks: Int = 15, missing: Set<Int> = []) -> OCRPixelImage {
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        func fill(_ xs: Range<Int>, _ ys: Range<Int>) {
            for y in ys { for x in xs {
                let index = (y * width + x) * 4
                rgba[index] = 150; rgba[index + 1] = 150; rgba[index + 2] = 155
            } }
        }
        fill(234..<240, 40..<360)
        for tick in 0..<ticks where !missing.contains(tick) {
            let y = 50 + tick * 20
            fill(240..<(tick % 3 == 0 ? 254 : 248), y..<(y + 2))
        }
        return OCRPixelImage(width: width, height: height, rgba: rgba)
    }

    private func calibration(mmolPerTwentyPixels: Double) -> OCRAxisCalibration {
        // Value change per normalized unit: 400 px is 20 ticks.
        OCRAxisCalibration(kind: .glucose, source: .numericAxisAnchors,
            slope: -mmolPerTwentyPixels * Double(height) / 20, intercept: 20,
            maximumResidual: 0, anchors: [])
    }

    func testPitchIsTheTickSpacing() throws {
        XCTAssertEqual(try XCTUnwrap(OCRLayoutDetector.glucoseTickPitch(image: image(), frame: frame)), 20, accuracy: 1e-9)
    }

    func testAMissingTickDoesNotChangeThePitch() throws {
        let pitch = try XCTUnwrap(OCRLayoutDetector.glucoseTickPitch(image: image(missing: [4]), frame: frame))
        XCTAssertEqual(pitch, 20, accuracy: 1e-9)
    }

    func testTooFewTicksGiveNoPitch() {
        XCTAssertNil(OCRLayoutDetector.glucoseTickPitch(image: image(ticks: 3), frame: frame))
    }

    func testCalibrationMustGiveOneMmolPerTick() {
        let pitch = OCRLayoutDetector.glucoseTickPitch(image: image(), frame: frame)
        XCTAssertTrue(OCRLayoutDetector.glucoseCalibrationMatchesTicks(
            calibration(mmolPerTwentyPixels: 1), tickPitch: pitch, imageHeight: height))
        // A label 6 read as 9 on a 3/6 axis doubles the scale.
        XCTAssertFalse(OCRLayoutDetector.glucoseCalibrationMatchesTicks(
            calibration(mmolPerTwentyPixels: 2), tickPitch: pitch, imageHeight: height))
        XCTAssertFalse(OCRLayoutDetector.glucoseCalibrationMatchesTicks(
            calibration(mmolPerTwentyPixels: 0.8), tickPitch: pitch, imageHeight: height))
    }

    func testWithoutTicksThereIsNoEvidenceAgainstTheLabels() {
        XCTAssertTrue(OCRLayoutDetector.glucoseCalibrationMatchesTicks(
            calibration(mmolPerTwentyPixels: 2), tickPitch: nil, imageHeight: height))
    }
}
