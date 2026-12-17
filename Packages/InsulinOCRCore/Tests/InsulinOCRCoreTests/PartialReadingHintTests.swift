import XCTest
@testable import InsulinOCRCore

final class PartialReadingHintTests: XCTestCase {
    private func observation(
        _ kind: ObservationKind, state: ObservationAmountState, amount: Double? = nil, texts: [(String?, Double)]
    ) -> RawObservation {
        RawObservation(
            kind: kind, startDate: Date(timeIntervalSince1970: 0), amount: amount,
            unit: kind == .bolus ? .insulinUnits : .grams, amountState: state,
            boundingBox: NormalizedBoundingBox(x: 0.2, y: 0.2, width: 0.1, height: 0.2),
            candidates: texts.map { ObservationCandidate(text: $0.0, confidence: $0.1) },
            confidence: .init(overall: 0.5, geometry: 1, recognition: 0.3, calibration: 1),
            provenance: .eventGeometry)
    }

    func testShowsDistinctReadingsWithADigitMostConfidentFirst() {
        let covered = observation(.bolus, state: .amountUnknown,
            texts: [("0.2", 0.3), (" 2 ", 1), ("2", 0.5), ("g", 1), (nil, 1), ("./IE", 0.3)])
        XCTAssertEqual(PartialReadingHint.texts(for: covered), ["2", "0.2"])
        XCTAssertEqual(PartialReadingHint.texts(for: covered, limit: 1), ["2"])
    }

    func testNothingForKnownAmountsOrOtherKinds() {
        XCTAssertEqual(PartialReadingHint.texts(for: observation(
            .carbohydrate, state: .known, amount: 35, texts: [("35 g", 0.5)])), [])
        XCTAssertEqual(PartialReadingHint.texts(for: observation(
            .glucose, state: .amountUnknown, texts: [("7", 1)])), [])
        XCTAssertEqual(PartialReadingHint.texts(for: observation(
            .carbohydrate, state: .amountUnknown, texts: [("g", 1)])), [])
    }
}
