import SwiftUI

struct CreditConsumptionChart: View {
    @State private var hoveredSlot: Int?
    let slots: CreditConsumptionSlots
    let scale: CGFloat
    let advance: () -> Void

    private var labelRowHeight: CGFloat { 10 * scale }

    private var reading: String {
        let amount = if let hoveredSlot { slots.amounts[hoveredSlot] } else { slots.latest }
        return amount.map { "\($0.formatted()) credits in 15 seconds" } ?? "No 15-second measurement"
    }

    var body: some View {
        Button(action: advance) {
            VStack(spacing: 2 * scale) {
                GeometryReader { geometry in
                    bars
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let point):
                                let count = CreditConsumptionSlots.count
                                let width = geometry.size.width
                                guard width > 0 else { return }
                                hoveredSlot = min(count - 1, max(0, Int(point.x / width * CGFloat(count))))
                            case .ended:
                                hoveredSlot = nil
                            }
                        }
                }
                .frame(height: 32 * scale)
                HStack {
                    Text("10m ago")
                    Spacer()
                    Text("Latest")
                }
                .frame(height: labelRowHeight)
                .overlay {
                    Text(reading)
                        .font(.system(size: 8 * scale, weight: .medium).monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .padding(.horizontal, 5 * scale)
                        .frame(height: labelRowHeight)
                        .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4 * scale))
                        .allowsHitTesting(false)
                }
            }
            .font(.system(size: 5.5 * scale))
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show allowance gauges")
        .accessibilityLabel("Credit consumption")
        .accessibilityValue(reading)
        .accessibilityHint("Show allowance gauges")
    }

    private var bars: some View {
        Canvas { context, size in
            let amounts = slots.amounts.map { $0.map { NSDecimalNumber(decimal: $0).doubleValue } }
            let maximum = slots.peak.map { NSDecimalNumber(decimal: $0).doubleValue } ?? 0
            let step = size.width / CGFloat(CreditConsumptionSlots.count)
            let gap = min(2 * scale, step / 3)
            if let hoveredSlot {
                let column = CGRect(x: CGFloat(hoveredSlot) * step, y: 0, width: step, height: size.height)
                context.fill(Path(roundedRect: column, cornerRadius: scale), with: .color(.primary.opacity(0.13)))
            }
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
    }
}
