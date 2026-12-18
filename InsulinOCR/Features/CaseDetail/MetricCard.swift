import SwiftUI

/// One released or withheld value. `reason` is set only when `value` is nil.
struct MetricValue {
    let title: LocalizedStringResource
    let value: Double?
    let unit: String
    let fractionDigits: Int
    let tint: Color
    let unavailableReason: String?
}

/// Total IOB as the leading number, the categories as its breakdown.
/// Every value keeps one combined accessibility element in the order
/// "title, value, unit" or "title, Nicht verfügbar, reason".
struct MetricSummaryCard: View {
    let total: MetricValue
    let basal: MetricValue
    let bolus: MetricValue
    let carbohydrates: MetricValue

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HeroMetric(metric: total)
            if let shares = iobShares {
                IOBShareBar(basal: shares.basal, bolus: shares.bolus,
                            basalTint: basal.tint, bolusTint: bolus.tint)
            }
            VStack(spacing: 0) {
                MetricRow(metric: basal)
                Divider()
                MetricRow(metric: bolus)
                Divider()
                MetricRow(metric: carbohydrates)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: .rect(cornerRadius: 16))
    }

    /// Shares are drawn only when both parts are released and positive.
    private var iobShares: (basal: Double, bolus: Double)? {
        guard let basalValue = basal.value, let bolusValue = bolus.value,
              basalValue + bolusValue > 0 else { return nil }
        let sum = basalValue + bolusValue
        return (basalValue / sum, bolusValue / sum)
    }
}

private struct HeroMetric: View {
    let metric: MetricValue

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(metric.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            if let value = metric.value {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(value, format: .number.precision(.fractionLength(metric.fractionDigits)))
                        .font(.largeTitle.monospacedDigit().weight(.bold))
                    Text(metric.unit)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("Nicht verfügbar")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                if let reason = metric.unavailableReason {
                    Text(reason)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct MetricRow: View {
    let metric: MetricValue

    var body: some View {
        // Child order is the VoiceOver order of the combined element:
        // "title, value, unit" or "title, Nicht verfügbar, reason".
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle()
                .fill(metric.tint)
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
            Text(metric.title)
            Spacer(minLength: 8)
            if let value = metric.value {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value, format: .number.precision(.fractionLength(metric.fractionDigits)))
                        .font(.body.monospacedDigit().weight(.semibold))
                    Text(metric.unit)
                        .foregroundStyle(.secondary)
                }
            } else {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Nicht verfügbar")
                        .foregroundStyle(.secondary)
                    if let reason = metric.unavailableReason {
                        Text(reason)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                            .lineLimit(2)
                    }
                }
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

private struct IOBShareBar: View {
    let basal: Double
    let bolus: Double
    let basalTint: Color
    let bolusTint: Color

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 2) {
                basalTint.frame(width: max(0, proxy.size.width * basal - 1))
                bolusTint
            }
            .clipShape(Capsule())
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}
