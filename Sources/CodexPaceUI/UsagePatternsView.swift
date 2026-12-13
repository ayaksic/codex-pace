import SwiftUI
import CodexPaceCore

public struct UsagePatternsView: View {
    private let patterns: UsagePatterns
    private let stale: Bool
    private let balance: Double
    private let mode: HistoryPaceMode
    private let coverage: Int
    private let adaptiveUse: Double?
    private let ghost: Double?

    public init(history: WeeklyUsageHistory, snapshot: PaceSnapshot, model: PaceViewModel) {
        self.init(history: history, snapshot: snapshot, model: model, comparison: nil)
    }

    init(history: WeeklyUsageHistory, snapshot: PaceSnapshot, model: PaceViewModel,
         comparison: HistoryComparison?) {
        let aligned = comparison ?? HistoryComparison(history: history, window: snapshot.weeklyWindow, asOf: snapshot.fetchedAt)
        let forecast = model.historyForecast(using: aligned)
        let hours = forecast?.hours
        mode = model.historyMode
        coverage = hours?.adaptive?.observedHours ?? 0
        patterns = UsagePatterns(history: history, snapshot: snapshot,
                                 deadline: model.plannedStoppingTime ?? snapshot.weeklyWindow.resetsAt, hours: hours, cached: aligned.profile)
        if mode == .adaptive, let rate = forecast?.projectedRate, let hours {
            let end = snapshot.fetchedAt.addingTimeInterval(Double(min(2, patterns.blocks.count)) * 10800)
            adaptiveUse = min(snapshot.weeklyWindow.usageRemainingPercent,
                              rate * hours.units(from: snapshot.fetchedAt, to: end) / 3600)
        } else {
            adaptiveUse = nil
        }
        stale = model.errorMessage != nil || !(0...2 * model.autoRefreshInterval).contains(model.now.timeIntervalSince(snapshot.fetchedAt))
        balance = snapshot.weeklyWindow.usageRemainingPercent
        ghost = aligned.ghost(at: snapshot.fetchedAt)
    }

    private func percent(_ amount: Double) -> String {
        amount.formatted(.number.precision(.fractionLength(0...2))) + "%"
    }

    private func time(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.hour().minute()
        style.timeZone = UsagePatterns.eastern.timeZone
        return date.formatted(style)
    }

    private var guidance: String {
        let next = patterns.blocks.prefix(2)
        let budget = next.reduce(0) { $0 + $1.budget }
        let span = next.count * 3
        let amounts = next.compactMap(\.estimate)
        if let adaptiveUse {
            let summary = "Next \(span)h · Projected \(percent(adaptiveUse)) · Budget \(percent(budget))"
            guard amounts.count == next.count else { return summary }
            let qualifier = next.contains { $0.preliminary } ? " (preliminary)" : ""
            return summary + "\nHistorical estimate \(percent(amounts.reduce(0, +)))\(qualifier)"
        }
        guard amounts.count == next.count else {
            return "Next \(span)h · Budget \(percent(budget)) · \(amounts.count) of \(next.count) blocks estimated"
        }
        let typical = amounts.reduce(0, +)
        let difference = typical - budget
        let preliminary = next.contains { $0.preliminary }
        let advice = difference > 0.5 ? "Consider deferring heavier work." :
            difference < -0.5 && !preliminary ? "There’s room for extra work." : ""
        let summary = "Next \(span)h · If active ≈\(percent(typical)) · Budget \(percent(budget))"
        let note = [preliminary ? "Preliminary estimate." : "", advice].filter { !$0.isEmpty }.joined(separator: " ")
        return note.isEmpty ? summary : summary + "\n" + note
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Usage patterns").font(.headline)
                Spacer()
                Text(mode.title).foregroundStyle(.secondary)
            }
            UsageHeatmap(profile: patterns.profile)
            if mode == .adaptive {
                Text(coverage < 2 ? "Using Active hours until more history is available." :
                    "Hourly history coverage · \(coverage)/21 outside quiet hours")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if stale {
                Text("Waiting for a fresh allowance reading.")
            } else {
                if let ghost {
                    let delta = balance - ghost
                    let direction = delta == 0 ? "Level with" : delta > 0 ? "ahead of" : "behind"
                    let gap = delta == 0 ? "" : "≈\(abs(delta).formatted()) points "
                    Text("\(gap)\(direction) the previous period at the same elapsed time.")
                } else {
                    Text("No matching reading in the previous period.")
                }
                if balance <= 0 {
                    Text("Allowance exhausted. Forecast resumes after reset.")
                } else if patterns.blocks.isEmpty {
                    Text("No full three-hour blocks left before the pacing deadline.")
                } else {
                    Text(guidance).fontWeight(.medium)
                    Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 6) {
                        GridRow {
                            Text("Start (ET)").frame(maxWidth: .infinity, alignment: .leading).gridColumnAlignment(.leading)
                            Text("Days")
                            Text(mode == .adaptive ? "Historical" : "Estimate")
                            Text("Budget")
                            Text("Difference")
                        }
                        .foregroundStyle(.secondary)
                        ForEach(patterns.blocks, id: \.start) { block in
                            GridRow {
                                Text(time(block.start))
                                Text(block.samples == 0 ? "—" : "\(block.samples)\(block.sameWeekday ? "*" : "")")
                                Text(block.estimate.map { (block.preliminary ? "~" : "") + percent($0) } ?? "—")
                                    .help(block.hourly ? "Hourly medians weighted by time. Days shows the smallest hourly sample." : "Median change across matching three-hour periods.")
                                Text(percent(block.budget))
                                if let delta = block.difference {
                                    Text(abs(delta) < 0.05 ? "0.0 pt" : delta.formatted(.number.sign(strategy: .always()).precision(.fractionLength(1))) + " pt")
                                        .foregroundStyle(delta > 0.5 ? Color.orange : delta < -0.5 ? Color.green : Color.secondary)
                                } else { Text("—") }
                            }
                        }
                    }
                    .monospacedDigit()
                    if let recent = patterns.recent, let typical = patterns.recentTypical {
                        Text("Last 3h · Used \(percent(recent)) · Typical \(percent(typical))")
                    }
                    Text("3-hour blocks · ~ Preliminary · Days shows the minimum sample." + (patterns.blocks.contains { $0.sameWeekday } ? " * Same weekday only." : ""))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if patterns.partial { Text("Some local logs could not be read.").foregroundStyle(.orange) }
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 410, alignment: .leading)
        .padding(16)
    }
}

private struct UsageHeatmap: View {
    let profile: HourlyUsage
    @Environment(\.colorScheme) private var scheme
    @State private var selected: Int?

    private func label(_ hour: Int) -> String {
        "\(hour % 12 == 0 ? 12 : hour % 12) \(hour < 12 ? "AM" : "PM")"
    }

    private func rateText(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }

    private func detail(_ hour: HourlyUsage.Hour) -> String {
        guard let rate = hour.rate else { return "\(label(hour.hour)) · No usable observations" }
        let count = "\(hour.days) \(hour.days == 1 ? "day" : "days")"
        let note = hour.shortened ? " · Preliminary, partial hours" : hour.preliminary ? " · Preliminary" : ""
        return "\(label(hour.hour)) · \(rateText(rate))% per hour · \(count)\(note)"
    }

    private var summary: String {
        if let selected { return detail(profile.hours[selected]) }
        let reliable = profile.hours.filter { $0.rate != nil && !$0.preliminary }
        let available = reliable.isEmpty ? profile.hours.filter { $0.rate != nil } : reliable
        guard let high = available.max(by: { ($0.rate ?? 0) < ($1.rate ?? 0) }),
              let low = available.min(by: { ($0.rate ?? 0) < ($1.rate ?? 0) }),
              let peak = high.rate, let minimum = low.rate else { return "No observed hours yet." }
        if peak == minimum { return detail(high) }
        let prefix = reliable.isEmpty ? "Preliminary · " : "3+ full samples · "
        return "\(prefix)High \(label(high.hour)) · \(rateText(peak))%     Low \(label(low.hour)) · \(rateText(minimum))%"
    }

    private func tile(_ hour: HourlyUsage.Hour, peak: Double) -> some View {
        let fill = hour.rate.map { value in
            Color.orange.opacity(0.12 + 0.68 * min(1, value / peak))
        } ?? Color.secondary.opacity(0.09)
        return Text(hour.rate.map(rateText) ?? "—")
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(scheme == .dark && (hour.rate ?? 0) / peak > 0.65 ? Color.black : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 24)
            .background(fill, in: RoundedRectangle(cornerRadius: 4))
            .overlay(alignment: .topTrailing) {
                if hour.preliminary { Circle().frame(width: 3, height: 3).padding(2) }
            }
            .overlay {
                if selected == hour.hour { RoundedRectangle(cornerRadius: 4).stroke(.primary) }
            }
            .accessibilityLabel(detail(hour))
            .onHover { inside in
                if inside { selected = hour.hour }
                else if selected == hour.hour { selected = nil }
            }
    }

    var body: some View {
        let peak = max(1, profile.hours.compactMap(\.rate).max() ?? 1)
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Observed % per hour · ET").fontWeight(.medium)
                Spacer()
                Text("• Preliminary   — Unknown").foregroundStyle(.secondary)
            }
            Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                GridRow {
                    Text("ET").hidden()
                    ForEach(0..<12, id: \.self) { i in Text("\(i == 0 ? 12 : i)") }
                }.foregroundStyle(.secondary)
                ForEach(0..<2, id: \.self) { row in
                    GridRow {
                        Text(row == 0 ? "AM" : "PM").foregroundStyle(.secondary)
                        ForEach(0..<12, id: \.self) { i in
                            tile(profile.hours[row * 12 + i], peak: peak)
                        }
                    }
                }
            }
            Text(summary).monospacedDigit()
        }
        .font(.caption)
    }
}
