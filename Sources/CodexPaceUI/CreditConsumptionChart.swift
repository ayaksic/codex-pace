import SwiftUI

struct CreditConsumptionChart: View {
    let slots: CreditConsumptionSlots
    let scale: CGFloat
    let advance: () -> Void

    private var summary: String {
        let readings = slots.amounts.compactMap { $0 }
        guard !readings.isEmpty else { return "No recent 15-second measurements" }
        let total = readings.reduce(0, +).formatted()
        return "\(total) credits across \(readings.count) of \(CreditConsumptionSlots.count) 15-second periods"
    }

    var body: some View {
        let peak = slots.amounts.compactMap { $0 }.max()
        let peakText = peak.map { "Peak \($0.formatted()) · " } ?? ""
        return Button(action: advance) {
            VStack(spacing: 4 * scale) {
                HStack {
                    Text("Credits used")
                        .fontWeight(.semibold)
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(peakText + "15s per slot")
                }
                Canvas { context, size in
                    let amounts = slots.amounts.map { $0.map { NSDecimalNumber(decimal: $0).doubleValue } }
                    let maximum = peak.map { NSDecimalNumber(decimal: $0).doubleValue } ?? 0
                    let step = size.width / CGFloat(CreditConsumptionSlots.count)
                    let gap = min(2 * scale, step / 3)
                    for (index, amount) in amounts.enumerated() {
                        let height = if let amount, maximum > 0 {
                            max(scale, size.height * amount / maximum)
                        } else {
                            scale
                        }
                        let rect = CGRect(x: CGFloat(index) * step + gap / 2, y: size.height - height,
                                          width: step - gap, height: height)
                        let color = if let amount {
                            amount > 0 ? PaceColors.usage : Color.secondary.opacity(0.65)
                        } else {
                            Color.secondary.opacity(0.22)
                        }
                        context.fill(Path(roundedRect: rect, cornerRadius: min(scale, height / 2)), with: .color(color))
                    }
                }
                .frame(height: 32 * scale)
                HStack {
                    Text("10m ago")
                    Spacer()
                    Text("Latest")
                }
            }
            .font(.system(size: 10 * scale))
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Credit consumption")
        .accessibilityValue(summary)
        .accessibilityHint("Show remaining usage and time bars")
        .help("\(summary). Click to show remaining usage and time bars.")
    }
}
