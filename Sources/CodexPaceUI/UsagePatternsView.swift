import SwiftUI
import CodexPaceCore

public struct UsagePatternsView: View {
    private let patterns: UsagePatterns
    private let stale: Bool
    private let balance: Double
    private let adaptive: Bool
    private let observedHours: Int
    private let quietHours: QuietHours
    private let projectedUse: Double?
    private let ghost: Double?
    @ObservedObject private var model: PaceViewModel
    private enum Tab { case allowance, quiet, workload }
    @State private var selection = Tab.allowance
    private var fixture: WorkloadHistory?

    public init(history: WeeklyUsageHistory, snapshot: PaceSnapshot, model: PaceViewModel,
                previewWorkload: WorkloadHistory? = nil, previewQuietHours: Bool = false) {
        let aligned = HistoryComparison(history: history, window: snapshot.weeklyWindow,
                                        asOf: snapshot.fetchedAt, workload: previewWorkload ?? model.pacingWorkload)
        self.init(history: history, snapshot: snapshot, model: model, comparison: aligned)
        fixture = previewWorkload
        _selection = State(initialValue: previewQuietHours ? .quiet : previewWorkload == nil ? .allowance : .workload)
    }

    init(history: WeeklyUsageHistory, snapshot: PaceSnapshot, model: PaceViewModel,
         comparison: HistoryComparison?) {
        self.model = model
        let aligned = comparison ?? HistoryComparison(history: history, window: snapshot.weeklyWindow, asOf: snapshot.fetchedAt, workload: model.pacingWorkload)
        let forecast = model.historyForecast(using: aligned)
        let hours = forecast?.hours
        adaptive = forecast != nil
        quietHours = hours?.quiet ?? .fixed
        observedHours = hours?.adaptive?.observedHours ?? 0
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

    private func weekday(_ date: Date) -> String {
        QuietHours.names[UsagePatterns.eastern.component(.weekday, from: date) - 1]
    }

    private func time(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.hour().minute()
        style.timeZone = UsagePatterns.eastern.timeZone
        return date.formatted(style)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Usage patterns", selection: $selection) {
                Text("Allowance").tag(Tab.allowance)
                Text("Quiet hours").tag(Tab.quiet)
                Text("Workload").tag(Tab.workload)
            }
            .pickerStyle(.segmented).labelsHidden()
            switch selection {
            case .allowance:
                BoundedContentLayout(maximumHeight: 560, fillsHeight: false, respectsProposal: true) {
                    allowanceContent.hidden().accessibilityHidden(true).allowsHitTesting(false)
                    ScrollView { allowanceContent }
                }
            case .quiet:
                quietContent
            case .workload:
                WorkloadPanel(model: model, fixture: fixture)
            }
        }
        .accessibilityElement(children: .contain)
        .font(.body)
        .monospacedDigit()
        .frame(width: 452, alignment: .leading)
        .padding(18)
    }

    @ViewBuilder private var quietContent: some View {
        if adaptive {
            QuietScheduleView(quiet: quietHours, showsWeeklyTotal: true)
            Divider()
            if quietHours.weekdays.isEmpty {
                Text("\(observedHours) hours observed outside quiet hours.")
            } else {
                Text("Each week carries twice the weight of the week before it.")
                if quietHours.weekdays.contains(where: { !$0.specific }) {
                    Text("Pace uses the overall pattern or the default schedule when a weekday has too few observations.")
                }
            }
            Text("An hour counts as quiet when usage falls below 25% of the median nonempty hour over the last 14 days. Pace excludes cached input.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            Text("All hours").font(.headline)
            Text("Quiet hours are inactive until Pace has usage rates for two different hours outside quiet time.")
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var allowanceContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            details
            if patterns.partial { Text("Some local logs could not be read.").foregroundStyle(PaceColors.warning) }
            Divider()
            UsageHeatmap(profile: patterns.profile)
        }
        .frame(width: 452)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var details: some View {
        if stale {
            Text("Waiting for a fresh allowance reading.")
        } else {
            if balance <= 0 {
                Text("Allowance exhausted. Forecast resumes after reset.")
            } else if patterns.blocks.isEmpty {
                Text("No full three-hour blocks left before the pacing deadline.")
            } else {
                outlook
            }
            comparisons
            if balance > 0 && !patterns.blocks.isEmpty {
                Divider()
                blockTable
            }
        }
    }

    private var outlook: some View {
        let next = patterns.blocks.prefix(2)
        let budget = next.reduce(0) { $0 + $1.budget }
        let estimates = next.compactMap(\.estimate)
        let complete = estimates.count == next.count
        let preliminary = next.contains { $0.preliminary }
        let historical = complete ? (preliminary ? "~" : "") + percent(estimates.reduce(0, +))
            : "\(estimates.count) of \(next.count) blocks"
        return VStack(spacing: 8) {
            HStack {
                Text("Next \(next.count * 3) hours").font(.headline)
                Spacer()
                if let projectedUse {
                    let gap = PatternGap(used: projectedUse, budget: budget)
                    Text(gap.points == 0 ? gap.label : gap.label + " budget").fontWeight(.semibold).foregroundStyle(gap.color)
                } else {
                    Text("Forecast unavailable").foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 0) {
                PatternMetric("Budget", percent(budget))
                PatternMetric("Expected use", projectedUse.map(percent) ?? "—",
                              color: (projectedUse ?? 0) > budget ? PaceColors.warning : .primary)
                PatternMetric(complete ? "Historical use" : "History available", historical)
            }
            .padding(.vertical, 9)
            .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
        }
    }

    private var comparisons: some View {
        VStack(spacing: 6) {
            if let recent = patterns.recent, let typical = patterns.recentTypical {
                HStack {
                    Text("Last 3 hours").foregroundStyle(.secondary)
                    Spacer()
                    Text("\(percent(recent)) used")
                    Text("vs. \(percent(typical)) typical").foregroundStyle(.secondary)
                }.accessibilityElement(children: .combine)
            }
            HStack {
                Text("Same point last period").foregroundStyle(.secondary)
                Spacer()
                if let ghost {
                    let gap = balance - ghost
                    Text(gap == 0 ? "Level" : "≈\(abs(gap).formatted(.number.precision(.fractionLength(0...2)))) pts \(gap > 0 ? "ahead" : "behind")")
                } else {
                    Text("No match").foregroundStyle(.secondary)
                }
            }.accessibilityElement(children: .combine)
        }
    }

    private var blockTable: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("3-hour blocks").font(.headline)
                Spacer()
                Text(adaptive ? "Adaptive" : "All hours").foregroundStyle(.secondary)
            }
            Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text("Start (ET)").frame(maxWidth: .infinity, alignment: .leading).gridColumnAlignment(.leading)
                    Text("Days")
                    Text("History")
                    Text("Budget")
                    Text("History vs. budget")
                }.foregroundStyle(.secondary)
                ForEach(patterns.blocks, id: \.start) { block in
                    GridRow {
                        HStack(spacing: 6) {
                            Text(weekday(block.start)).foregroundStyle(.secondary)
                                .frame(width: 30, alignment: .leading)
                            Text(time(block.start))
                        }
                        .focusable()
                        Text(block.samples == 0 ? "—" : "\(block.samples)\(block.sameWeekday ? "*" : "")")
                        Text(block.estimate.map { (block.preliminary ? "~" : "") + percent($0) } ?? "—")
                            .help(block.hourly ? "Hourly medians weighted by time. Days shows the smallest hourly sample." : "Median change across matching three-hour periods.")
                        Text(percent(block.budget))
                        if let amount = block.estimate {
                            let gap = PatternGap(used: amount, budget: block.budget)
                            Text(gap.label).foregroundStyle(abs(block.difference ?? 0) > 0.5 ? gap.color : Color.secondary)
                        } else { Text("—").foregroundStyle(.secondary) }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(weekday(block.start)) \(time(block.start)) Eastern, \(block.samples) days, \(block.preliminary ? "preliminary" : ""), historical use \(block.estimate.map(percent) ?? "unknown"), budget \(percent(block.budget)), difference \(block.difference?.formatted(.number.precision(.fractionLength(2))) ?? "unknown") points")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if patterns.blocks.contains(where: { $0.hourly || $0.sameWeekday }) {
                let notes = [patterns.blocks.contains { $0.sameWeekday } ? "* Same weekday only" : nil,
                             patterns.blocks.contains { $0.hourly } ? "Hourly estimates use the smallest day count." : nil]
                Text(notes.compactMap { $0 }.joined(separator: "   "))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

struct PatternGap {
    let points: Double
    init(used: Double, budget: Double) {
        // Compare the displayed figures so the difference agrees with their rounding.
        points = ((used * 100).rounded() - (budget * 100).rounded()) / 100
    }
    var label: String {
        if points == 0 { return "On budget" }
        let unit = abs(points) == 1 ? "pt" : "pts"
        return "\(abs(points).formatted()) \(unit) \(points > 0 ? "over" : "under")"
    }
    var color: Color { points > 0 ? PaceColors.warning : PaceColors.success }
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
                    Text(model.historyExchange.label).font(.callout).foregroundStyle(.secondary)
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
        let prefix = reliable.isEmpty ? "Preliminary" : "3+ full samples"
        return "High \(rateText(peak))% at \(label(high.hour))   ·   Low \(rateText(minimum))% at \(label(low.hour))   ·   \(prefix)"
    }

    private func tile(_ hour: HourlyUsage.Hour, peak: Double) -> some View {
        let fill = hour.rate.map { value in
            Color.orange.opacity(0.12 + 0.68 * min(1, value / peak))
        } ?? Color.secondary.opacity(0.09)
        return Text(hour.rate.map { (hour.preliminary ? "~" : "") + rateText($0) } ?? "—")
            .font(.system(size: 11, weight: .medium).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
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
                Text("Use per hour (%, ET)").font(.headline)
                Spacer()
                Text("~ Preliminary    — Unknown").foregroundStyle(.secondary)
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
            Text(summary).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
        }
        .font(.callout)
    }
}
