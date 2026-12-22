import SwiftUI
import CodexPaceCore

public struct UsagePatternsView: View {
    @Environment(\.colorScheme) private var scheme
    private let patterns: UsagePatterns
    private let stale: Bool
    private let balance: Double
    private let adaptive: Bool
    private let schedule: String
    private let quietHours: QuietHours
    private let projectedUse: Double?
    private let ghost: Double?
    @ObservedObject private var model: PaceViewModel
    @State private var showsWorkload = false
    private var fixture: WorkloadHistory?

    public init(history: WeeklyUsageHistory, snapshot: PaceSnapshot, model: PaceViewModel,
                previewWorkload: WorkloadHistory? = nil) {
        self.init(history: history, snapshot: snapshot, model: model, comparison: nil)
        fixture = previewWorkload
        _showsWorkload = State(initialValue: previewWorkload != nil)
    }

    init(history: WeeklyUsageHistory, snapshot: PaceSnapshot, model: PaceViewModel,
         comparison: HistoryComparison?) {
        self.model = model
        let aligned = comparison ?? HistoryComparison(history: history, window: snapshot.weeklyWindow, asOf: snapshot.fetchedAt, workload: model.pacingWorkload)
        let forecast = model.historyForecast(using: aligned)
        let hours = forecast?.hours
        adaptive = forecast != nil
        let quiet = hours?.quiet ?? .fixed
        quietHours = quiet
        schedule = "\(quiet.learned ? "Learned" : "Default") · \(quiet.label) · \(hours?.adaptive?.observedHours ?? 0) hours observed outside breaks"
        patterns = UsagePatterns(history: history, snapshot: snapshot,
                                 deadline: model.plannedStoppingTime ?? snapshot.weeklyWindow.resetsAt, hours: hours, cached: aligned.profile)
        projectedUse = WorkloadOutlook(snapshot: snapshot, deadline: model.plannedStoppingTime ?? snapshot.weeklyWindow.resetsAt,
                                      hours: hours, rate: model.hourlyRates?.recentPerHour, forecast: forecast)?.projected
        stale = !model.hasCurrentUsageReading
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
        let summary = "Next \(span)h · Budget \(percent(budget))"
        guard let projectedUse else { return summary + " · Forecast unavailable" }
        // Keep the displayed difference consistent with both rounded figures.
        let delta = ((projectedUse * 100).rounded() - (budget * 100).rounded()) / 100
        let difference = abs(delta) < 0.005 ? "On budget" :
            "\(abs(delta).formatted(.number.precision(.fractionLength(0...2)))) pts \(delta > 0 ? "over" : "under")"
        return "\(summary) · Projected \(percent(projectedUse)) · \(difference)"
    }

    private var historical: String {
        let blocks = patterns.blocks.prefix(2)
        let estimates = blocks.compactMap(\.estimate)
        guard estimates.count == blocks.count else {
            return "History · \(estimates.count) of \(blocks.count) blocks estimated"
        }
        let note = blocks.contains { $0.preliminary } ? " · ~ Preliminary" : ""
        return "Historical use · \(blocks.count * 3)h · \(percent(estimates.reduce(0, +)))\(note)"
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Usage patterns", selection: $showsWorkload) {
                    Text("Allowance").tag(false)
                    Text("Workload").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 212)
                Spacer()
                if !showsWorkload { Text(adaptive ? "Adaptive" : "All hours").foregroundStyle(.secondary) }
            }
            if showsWorkload {
                WorkloadPanel(model: model, fixture: fixture)
            } else {
                allowanceContent
            }
        }
        .accessibilityElement(children: .contain)
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 410, alignment: .leading)
        .padding(16)
    }

    @ViewBuilder private var allowanceContent: some View {
        if !stale && balance > 0 && !patterns.blocks.isEmpty {
            Text(guidance).fontWeight(.semibold).focusable()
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
                Text(historical).fontWeight(.medium)
                Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 6) {
                    GridRow {
                        Text("Start (ET)").frame(maxWidth: .infinity, alignment: .leading).gridColumnAlignment(.leading)
                        Text("Days")
                        Text("History")
                        Text("Budget")
                        Text("History − budget")
                    }
                    .foregroundStyle(.secondary)
                    ForEach(patterns.blocks, id: \.start) { block in
                        GridRow {
                            Text(time(block.start)).focusable()
                                .accessibilityLabel("\(time(block.start)) Eastern, \(block.samples) days, \(block.preliminary ? "preliminary" : ""), historical use \(block.estimate.map(percent) ?? "unknown"), budget \(percent(block.budget)), difference \(block.difference?.formatted(.number.precision(.fractionLength(1))) ?? "unknown") points")
                            Text(block.samples == 0 ? "—" : "\(block.samples)\(block.sameWeekday ? "*" : "")")
                            Text(block.estimate.map { (block.preliminary ? "~" : "") + percent($0) } ?? "—")
                                .help(block.hourly ? "Hourly medians weighted by time. Days shows the smallest hourly sample." : "Median change across matching three-hour periods.")
                            Text(percent(block.budget))
                            if let delta = block.difference {
                                Text(abs(delta) < 0.05 ? "0.0 pt" : delta.formatted(.number.sign(strategy: .always()).precision(.fractionLength(1))) + " pt")
                                    .foregroundStyle(delta > 0.5 ? (scheme == .dark ? Color.orange : Color.brown) : delta < -0.5 ? (scheme == .dark ? Color.green : Color(red: 0, green: 0.4, blue: 0.2)) : Color.secondary)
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
        UsageHeatmap(profile: patterns.profile)
        if adaptive {
            if quietHours.weekdays.isEmpty {
                Text(schedule).font(.caption).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Quiet hours · ET").foregroundStyle(.secondary)
                        .help("Hours below 25% of the median nonempty hour over the last 14 days count as quiet. Uses fresh input and output tokens.")
                    HStack(spacing: 2) {
                        ForEach([1,2,3,4,5,6,0], id: \.self) { index in
                            let day = quietHours.weekdays[index]
                            let window = day.window
                            VStack(spacing: 3) {
                                Text(QuietHours.names[index]).foregroundStyle(.secondary)
                                Text(window.compactLabel).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                                Text(day.specific ? "\(day.dates) days" : quietHours.learned ? "Overall" : "Default")
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .help("\(QuietHours.names[index]) · \(window.label) · \(day.dates) dates with activity")
                        }
                    }
                }.font(.caption)
            }
        }
    }
}

struct WorkloadPanel: View {
    @ObservedObject var model: PaceViewModel
    var fixture: WorkloadHistory? = nil
    @State private var allMacs = true
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.workloadFailed {
                Text("Workload refresh failed. Saved data may be out of date.").foregroundStyle(.orange)
            }
            if let history = fixture ?? model.workload {
                HStack {
                    Picker("Workload source", selection: $allMacs) {
                        Text("All Macs").tag(true)
                        Text("This Mac").tag(false)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 168)
                    Spacer()
                    Text(model.historyExchange.label).font(.caption).foregroundStyle(.secondary)
                        .help(model.historyExchange.received.map { "Peer history read from iCloud cache " + $0.formatted() } ?? "No matching peer history received.")
                }
                WorkloadView(allMacs ? (model.combined?.workload ?? history) : history,
                             allMacs: allMacs && model.combined != nil)
            } else if model.snapshot?.accountID?.isEmpty != false {
                Text("Waiting for a verified Codex account.")
            } else if !model.workloadFailed {
                ProgressView("Reading local workload…").controlSize(.small)
            }
        }
    }
}

private struct UsageHeatmap: View {
    let profile: HourlyUsage
    @Environment(\.colorScheme) private var scheme
    @State private var hovered: Int?
    @FocusState private var focused: Int?
    private var selected: Int? { hovered ?? focused }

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
        return Text(hour.rate.map { (hour.preliminary ? "~" : "") + rateText($0) } ?? "—")
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(scheme == .dark && (hour.rate ?? 0) / peak > 0.65 ? Color.black : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 24)
            .background(fill, in: RoundedRectangle(cornerRadius: 4))
            .focusable()
            .focused($focused, equals: hour.hour)
            .overlay {
                if selected == hour.hour { RoundedRectangle(cornerRadius: 4).stroke(.primary) }
            }
            .accessibilityLabel(detail(hour))
            .onHover { inside in
                if inside { hovered = hour.hour }
                else if hovered == hour.hour { hovered = nil }
            }
    }

    var body: some View {
        let peak = max(1, profile.hours.compactMap(\.rate).max() ?? 1)
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Observed % per hour · ET").fontWeight(.medium)
                Spacer()
                Text("~ Preliminary   — Unknown").foregroundStyle(.secondary)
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
