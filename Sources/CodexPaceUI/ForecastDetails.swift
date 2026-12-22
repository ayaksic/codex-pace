import CodexPaceCore
import SwiftUI

@MainActor package struct ForecastDetails: View {
    let chart: WeeklyHistoryChart
    private static let gap: CGFloat = 8

    init(chart: WeeklyHistoryChart) { self.chart = chart }

    package init(history: WeeklyUsageHistory, snapshot: PaceSnapshot, model: PaceViewModel,
                 workload: WorkloadHistory?) {
        let comparison = HistoryComparison(history: history, window: snapshot.weeklyWindow,
                                           asOf: snapshot.fetchedAt, workload: workload)
        self.init(chart: WeeklyHistoryChart(history: history, snapshot: snapshot, model: model,
                                            scale: 1, comparison: comparison))
    }

    package var body: some View {
        BoundedContentLayout(maximumHeight: 620, fillsHeight: false, respectsProposal: true) {
            contents.frame(width: 378).hidden().accessibilityHidden(true)
            ScrollView { contents }
        }
        .font(.body)
        .monospacedDigit()
        .textSelection(.enabled)
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 12) {
            timing
            Divider()
            allowance
            if let quiet = chart.forecast?.hours.quiet {
                Divider()
                schedule(quiet)
            }
            Divider()
            basis
        }
        .padding(18)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Self.gap) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(value).fontWeight(.medium).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private var timing: some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            if chart.fresh, chart.snapshot.weeklyWindow.usageRemainingPercent > 0, let date = chart.runoutAt {
                HStack(alignment: .firstTextBaseline) {
                    Label("Estimated runout", systemImage: "hourglass").font(.headline)
                    Spacer()
                    Text(date.paceTimestamp).font(.title3.bold())
                }
                .foregroundStyle(PaceColors.warning)
                .accessibilityElement(children: .combine)
                row("Time until runout", countdown(date))
            } else if chart.fresh, let forecast = chart.forecast, let balance = forecast.projectedBalance {
                HStack(alignment: .firstTextBaseline) {
                    Text("Projected balance").font(.headline)
                    Spacer()
                    Text("≈\(chart.percent(balance)) left").font(.title3.bold())
                }
                .accessibilityElement(children: .combine)
                row("Time to \(chart.stoppingTime == chart.reset.date ? "reset" : "stop")", countdown(forecast.hours.deadline))
            } else {
                Text(chart.outcome).font(.title3.bold())
            }
            if chart.fresh, let stop = chart.stopUntil {
                row("Pause until", stop.paceTimestamp + "  (" + countdown(stop) + ")")
            }
            if let idle = chart.idlePeriod {
                row("Planned idle", idle.start.paceTimestamp + " – " + idle.end.paceTimestamp)
            }
            if chart.pacingTarget.kind == .bankedResetExpiry {
                row("Banked reset expires", chart.pacingTarget.date.paceTimestamp)
            }
            row(chart.reset.kind == .manualEstimate ? "Estimated reset" : "Weekly reset", chart.reset.date.paceTimestamp)
        }
    }

    private func countdown(_ date: Date) -> String {
        Duration.seconds(max(0, floor(date.timeIntervalSince(chart.now))))
            .formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .narrow))
    }

    private func metric(_ label: String, _ value: String, color: Color = .primary) -> some View {
        VStack(spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).foregroundStyle(color)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var allowance: some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            HStack(spacing: 0) {
                metric(chart.fresh ? "Left now" : "Last reading",
                       chart.percent(chart.snapshot.weeklyWindow.usageRemainingPercent), color: PaceColors.usage)
                if chart.now >= chart.snapshot.weeklyWindow.startedAt {
                    metric(chart.targetLabel, chart.evenPaceText, color: PaceColors.time)
                }
                if let ghost = chart.comparison?.ghost(at: chart.snapshot.fetchedAt) {
                    metric("Last period", "\(Int(ghost.rounded()))%")
                        .help("Allowance left at the same point in the previous observed period")
                }
            }
            .padding(.vertical, 9)
            .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
            if chart.fresh, let rates = chart.hourlyRates {
                row("Recent use", rates.recentPercent + " per hour")
                if chart.forecast == nil { row("Available per hour", rates.remainingPercent) }
            }
            if let plan = chart.outlook {
                row("Next hour’s budget", chart.forecast?.nextHourBudget == nil ? chart.percent(plan.next) : chart.nextBudgetText)
                if plan.span > 0 {
                    HStack(spacing: 0) {
                        Text("Next \(plan.span) hours").fontWeight(.medium)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        metric("Budget", chart.percent(plan.budget))
                        metric("Expected use", plan.projected.map(chart.percent) ?? "Unavailable",
                               color: (plan.projected ?? 0) > plan.budget ? PaceColors.warning : .primary)
                    }
                    .help(chart.forecastHelp(plan))
                }
            }
        }
    }

    private func schedule(_ quiet: QuietHours) -> some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            HStack {
                Label("Quiet hours", systemImage: "moon").font(.headline)
                Spacer()
                Text("Eastern time").foregroundStyle(.secondary)
            }
            if quiet.weekdays.isEmpty {
                row(quiet.learned ? "Every day" : "Default", quiet.overall.scheduleTime)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                    ForEach([1, 2, 3, 4, 5, 6, 0], id: \.self) { index in
                        let day = quiet.weekdays[index]
                        GridRow {
                            Text(QuietHours.names[index]).fontWeight(.medium)
                            Text(day.window.scheduleTime)
                                .foregroundStyle(day.window.count == 0 ? Color.secondary : .primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(day.specific ? "\(day.dates) dates" : quiet.learned ? "Overall" : "Default")
                                .foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private var basis: some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            row(chart.forecast == nil ? "All hours" : "Adaptive",
                chart.status(hasReadings: !chart.readings.isEmpty) ?? "\(chart.readings.count.formatted()) readings")
            if let explanation = chart.forecast?.forecastExplanation, !explanation.isEmpty {
                Text(explanation).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
