import Foundation

/// What recognition saw on an event label whose amount stayed unknown: the
/// visible rest of a cut or covered label, such as "1(" in front of a
/// covered "10 g". It helps the user read the screenshot crop and is shown
/// as text only. It never becomes an amount, a suggestion or a default.
///
/// Presentation state only: it never feeds extraction or calculation.
public enum PartialReadingHint {
    public static func texts(for observation: RawObservation, limit: Int = 3) -> [String] {
        guard [.bolus, .carbohydrate, .eventStem].contains(observation.kind),
              observation.amountState == .amountUnknown else { return [] }
        var seen = Set<String>()
        return observation.candidates
            .sorted { $0.confidence > $1.confidence }
            .compactMap { $0.text?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { text in
                // A unit or punctuation alone says nothing about the amount.
                text.contains(where: \.isNumber) && seen.insert(text).inserted
            }
            .prefix(max(0, limit))
            .map { $0 }
    }
}
