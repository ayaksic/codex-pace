import AppKit
import CodexPaceCore
import SwiftUI

func runoutPrecedesStoppage(runout: Date?, stoppage: Date?) -> Bool {
    guard let runout, let stoppage else { return false }
    return runout < stoppage
}

public struct PaceMenuView: View {
    @ObservedObject var model: PaceViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding private var isLargeDisplay: Bool
    @State private var isShowingCreditEditor = false
    @State private var isShowingBuildDetails = false
    @State private var isShowingResetEditor = false
    @State private var isEditingZeroTarget = false
    @State private var draftZeroTarget = Date()
    @State private var isShowingPlanDetails = false
    @State private var isShowingIdleEditor = false
    @State private var isShowingWeeklyTimeline: Bool
    private let showsDisplaySizeControl: Bool
    private let popOutAction: (() -> Void)?
    private let maximumHeight: CGFloat
    private let scaleOverride: CGFloat?

    public init(
        model: PaceViewModel,
        isLargeDisplay: Binding<Bool>? = nil,
        showsWeeklyTimelineInitially: Bool = false,
        maximumHeight: CGFloat = .infinity,
        displayScale: CGFloat? = nil,
        popOutAction: (() -> Void)? = nil
    ) {
        self.model = model
        self._isLargeDisplay = isLargeDisplay ?? .constant(false)
        self._isShowingWeeklyTimeline = State(
            initialValue: showsWeeklyTimelineInitially
        )
        self.showsDisplaySizeControl = isLargeDisplay != nil
        self.popOutAction = popOutAction
        self.maximumHeight = maximumHeight
        self.scaleOverride = displayScale
    }

    public var body: some View {
        responsiveContent
            .fixedSize(horizontal: false, vertical: true)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: PaceContentSizeKey.self, value: geometry.size)
                }
            }
            .sheet(isPresented: $isShowingCreditEditor) {
                CreditExpirationEditor(model: model)
            }
            .sheet(isPresented: $isShowingResetEditor) {
                ResetOverrideEditor(model: model)
            }
            .sheet(isPresented: $isShowingIdleEditor) {
                PlannedIdleEditor(model: model)
            }
    }

    @ViewBuilder private var responsiveContent: some View {
        if maximumHeight.isInfinite {
            scaledContent(presentsBuildDetails: true)
        } else {
            BoundedContentLayout(maximumHeight: maximumHeight) {
                // The measurement copy must never share presentation ownership
                // with the visible copy: dismissing its hidden popover also
                // dismissed the real popover on the next model/timer update.
                scaledContent(presentsBuildDetails: false).hidden().accessibilityHidden(true)
                ScrollView(.vertical) {
                    scaledContent(presentsBuildDetails: true)
                }
            }
        }
    }

    private func scaledContent(presentsBuildDetails: Bool) -> some View {
        VStack(spacing: PaceMenuLayout.groupGap * displayScale) {
            PaceToolbarLayout(opticalInset: 1.25 * displayScale) {
                header(presentsBuildDetails: presentsBuildDetails)
                    // Native symbol bounds can round up at larger sizes.
                    .frame(height: 16 * displayScale)
            }
            if let snapshot = model.snapshot {
                if let plan = model.allowancePlan {
                    allowanceSummary(plan, weeklyWindow: snapshot.weeklyWindow)
                } else {
                    metrics(paceLabel: model.paceMetricLabel, paceColor: headerColor)
                    comparison(snapshot)
                }
            } else {
                unavailable
            }
            VStack(spacing: PaceMenuLayout.groupGap * displayScale) {
                if let snapshot = model.snapshot { details(snapshot) }
                ForEach(model.visibleExpirationRows) { row in
                    switch row {
                    case .usageCredits: usageCredits
                    case .bankedReset(let credit): bankedReset(credit)
                    }
                }
                if model.bankedResetCountWithoutDetails > 0 {
                    Text(expirationDetailsUnavailableText)
                        .font(.system(size: 12 * displayScale)).foregroundStyle(PaceColors.secondary)
                        .frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
                }
                if model.snapshot != nil, let error = model.errorMessage {
                    Text(error)
                        .font(.system(size: 12 * displayScale))
                        .foregroundStyle(PaceColors.warning)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.system(size: 13 * displayScale))
        .padding(.horizontal, PaceMenuLayout.horizontalPadding * displayScale)
        .padding(.vertical, PaceMenuLayout.groupGap * displayScale)
        .frame(width: PaceMenuLayout.width * displayScale)
        .environment(\.paceContentScale, displayScale)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: PaceNaturalContentSizeKey.self,
                    value: PaceNaturalMeasurement(size: geometry.size, hasReading: model.snapshot != nil))
            }
        }
    }

    private func header(presentsBuildDetails: Bool) -> some View {
        HStack(spacing: 12 * displayScale) {
            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Image(systemName: "xmark.circle")
            }
            .buttonStyle(.plain)
            .help("Quit Codex Pace")
            .accessibilityLabel("Quit Codex Pace")
            Button {
                isShowingResetEditor = true
            } label: {
                Image(systemName: "calendar.badge.clock")
                    .foregroundStyle(model.isManualResetActive ? Color.accentColor : .primary)
            }
            .buttonStyle(.plain)
            .help(model.isManualResetActive ? "Edit reset estimate" : "Set reset estimate")
            .accessibilityLabel(
                model.isManualResetActive ? "Edit reset estimate" : "Set reset estimate"
            )
            Button {
                isShowingIdleEditor = true
            } label: {
                Image(systemName: "moon.zzz")
                    .font(.system(size: 11 * displayScale))
                    .foregroundStyle(model.plannedIdleSeconds > 0 ? Color.accentColor : .primary)
            }
            .buttonStyle(.plain)
            .help("Adjust planned idle time")
            .accessibilityLabel("Adjust planned idle time")
            .disabled(model.remainingTargetSeconds <= 0)
            versionStatus(presentsBuildDetails: presentsBuildDetails)
            Spacer(minLength: 8 * displayScale)
            if let countdown = model.nextRefreshCountdownFields {
                Text(DurationDisplay(fields: countdown).compactText)
                    .font(Font.system(size: 11 * displayScale))
                    .foregroundStyle(PaceColors.secondary)
                    .monospacedDigit()
                    .help(model.nextRefreshAt.map { "Next update: \($0.formatted(date: .abbreviated, time: .complete))" } ?? "")
            }
            if model.isRefreshing {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.75 * displayScale)
                    .frame(width: 16 * displayScale, height: 16 * displayScale)
            }
            Button {
                Task { await model.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.plain)
            .help("Refresh usage")
            .disabled(model.isRefreshing)
            if showsDisplaySizeControl {
                Button {
                    isLargeDisplay.toggle()
                } label: {
                    Text(isLargeDisplay ? "1×" : "2×")
                        .font(Font.system(size: 12 * displayScale, weight: .medium))
                }
                .buttonStyle(.plain)
                .help(isLargeDisplay ? "Use standard window size" : "Double window size")
                .accessibilityLabel(
                    isLargeDisplay ? "Use standard window size" : "Double window size"
                )
            }
            if let popOutAction {
                Button(action: popOutAction) {
                    Image(systemName: "macwindow")
                }
                .buttonStyle(.plain)
                .help("Open Codex Pace window")
                .accessibilityLabel("Open Codex Pace window")
            }
        }
        .padding(.horizontal, PaceMenuLayout.barInset * displayScale)
        .frame(maxWidth: .infinity)
    }

    private func allowanceSummary(_ plan: AllowancePlan, weeklyWindow: UsageWindow) -> some View {
        let weeklyReset = weeklyWindow.resetsAt
        let date = plan.deadline.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        let resetDate = weeklyReset.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
        let resetLabel = "Weekly reset · \(resetDate)"
        let activeSeconds = model.activeTimeRemainingSeconds
        let timeLeft = (model.effectiveWeeklyWindow ?? weeklyWindow).timeRemainingPercent(at: model.now)
        let exhausted = plan.availableNow == 0
        let projected = model.projectedWeeklyZero
        let zero = exhausted ? model.now : projected.flatMap { $0 >= model.now ? $0 : nil }
        let margin = zero.map { weeklyReset.timeIntervalSince($0) }
        let status: (label: String, color: Color)
        if exhausted {
            status = ("Redeem now", PaceColors.success)
        } else if let target = model.zeroTarget {
            if target <= model.now { status = ("Target passed", PaceColors.warning) }
            else if let zero { status = zero <= target ? ("On track for target", PaceColors.success) : ("Speed up for target", PaceColors.warning) }
            else { status = ("No estimate", PaceColors.secondary) }
        } else if let margin {
            status = margin > 0 ? ("On track to redeem", PaceColors.success) : ("Speed up", PaceColors.warning)
        } else {
            status = ("No estimate", PaceColors.secondary)
        }
        let balanceText = model.usageRemainingPercentageText
        let timeText = model.timeRemainingPercentageText
        return VStack(spacing: PaceMenuLayout.groupGap * displayScale) {
            metrics(paceLabel: status.label, paceColor: status.color)
            comparisonBars(budgetLeft: plan.availableNow, timeLeft: timeLeft,
                           days: plan.deadline.timeIntervalSince(plan.startsAt) / 86_400,
                           resetMarker: (plan.weeklyRefreshFraction(at: weeklyReset), resetLabel),
                           description: "Weekly usage timeline. \(resetLabel). Banked reset expires \(date).",
                           remaining: "\(balanceText) of weekly allowance left, \(timeText) of the week left")
            if !exhausted {
                zeroTargetControl(weeklyReset: weeklyReset)
            }
            Button { isShowingPlanDetails.toggle() } label: {
                VStack(spacing: PaceMenuLayout.pairGap * displayScale) {
                    if model.zeroTarget == nil, zero != nil, let cutoff = model.resumeBeforeWeeklyRefresh {
                        if cutoff > model.now {
                            let resume = cutoff.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                            Text("If you pause now, resume before \(resume) at your usual pace.")
                                .fontWeight(.semibold)
                        } else {
                            Text("No room to pause at your usual pace. Increase usage to finish before the refresh.")
                                .fontWeight(.semibold)
                        }
                    }
                    if exhausted {
                        Text("0% remaining · Redeem your banked reset in Codex now.")
                    } else if let zero {
                        let zeroDate = zero.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                        Text("\(percent(plan.availableNow, places: 0)) available now · Projected zero \(zeroDate)")
                    } else {
                        Text("\(percent(plan.availableNow, places: 0)) available now · Waiting for a usage reading to project zero.")
                    }
                    if let margin, margin > 0 {
                        let buffer = Duration.seconds(margin).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
                        Text(exhausted ? "\(buffer) to redeem before the weekly refresh."
                             : "On track to redeem · \(buffer) between projected zero and the weekly refresh.")
                    } else if margin != nil {
                        Text("At this pace, there’s no time to redeem at zero before the weekly refresh.")
                    }
                    Text("Weekly refresh · \(resetDate)")
                        .foregroundStyle(PaceColors.secondary)
                }
                .font(.system(size: 13 * displayScale))
                .multilineTextAlignment(.center)
            }
            .buttonStyle(.plain)
            .help("Show hourly pace and allowance details")
            .popover(isPresented: $isShowingPlanDetails) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Redeem before the weekly refresh").font(.headline)
                    Text("Projected zero assumes you continue at your average rate since the week began. The resume cutoff assumes you pause first, then return to that same rate. At the cutoff, you would reach zero exactly at the weekly refresh. Restarting earlier leaves time to redeem.")
                    if model.plannedIdleSeconds > 0 {
                        Text("The projection includes your remaining planned idle time.")
                    }
                    Text("Banked reset expires \(date). If you wait for the weekly refresh, you’ll have \(plan.timeToUseNextAllowance(after: weeklyReset)) before expiration.")
                    if let rate = plan.hourlyRate(activeSeconds: activeSeconds) {
                        Text("To reach zero by the weekly refresh: \(percent(rate, places: 2)) of one weekly allowance per \(model.plannedIdleSeconds > 0 ? "active " : "")hour.")
                    }
                }
                .padding()
                .frame(width: 310, alignment: .leading)
            }
            if !exhausted, zero != nil {
                usageScenarios(weeklyReset: weeklyReset)
            }
        }
    }

    private func zeroTargetControl(weeklyReset: Date) -> some View {
        let target = model.zeroTarget
        let label = target.map { "Reach zero by " + $0.formatted(.dateTime.weekday().month().day().hour().minute()) }
        return VStack(spacing: 3 * displayScale) {
            Button {
                let saturday = Calendar.current.nextDate(after: model.now, matching: DateComponents(hour: 12, weekday: 7), matchingPolicy: .nextTime)
                draftZeroTarget = target ?? saturday.flatMap { $0 < weeklyReset ? $0 : nil }
                    ?? model.now.addingTimeInterval(weeklyReset.timeIntervalSince(model.now) / 2)
                isEditingZeroTarget = true
            } label: {
                Label(label ?? "Set a target to reach zero", systemImage: "calendar")
            }
            .popover(isPresented: $isEditingZeroTarget) {
                VStack(alignment: .leading, spacing: 10) {
                    DatePicker("Reach zero by", selection: $draftZeroTarget, displayedComponents: [.date, .hourAndMinute])
                    Text("Choose a future time before the weekly refresh.")
                        .font(.caption)
                    HStack {
                        if target != nil {
                            Button("Clear target") { model.setZeroTarget(nil); isEditingZeroTarget = false }
                        }
                        Spacer()
                        Button("Save target") { model.setZeroTarget(draftZeroTarget); isEditingZeroTarget = false }
                            .disabled(draftZeroTarget <= model.now || draftZeroTarget >= weeklyReset)
                    }
                }.padding()
            }
            if let target {
                if let rate = model.zeroTargetHourlyRate {
                    let multiple = model.zeroTargetRateMultiple.map { " · " + $0.formatted(.number.precision(.fractionLength(2))) + "× usual" } ?? ""
                    if let zero = model.projectedWeeklyZero, zero >= model.now {
                        let gap = target.timeIntervalSince(zero)
                        let difference = Duration.seconds(abs(gap)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
                        Text(abs(gap) < 60 ? "Usual pace projects zero within a minute of your target."
                             : "Usual pace projects zero \(difference) \(gap >= 0 ? "before" : "after") your target.")
                    }
                    Text("Target pace: \(percent(rate, places: 2)) of a weekly allowance per \(model.plannedIdleSeconds > 0 ? "active " : "")hour\(multiple)")
                } else {
                    Text(target <= model.now ? "Target time has passed." : "Planned idle time fills the time left before your target.")
                }
            }
        }
        .font(.system(size: 13 * displayScale))
    }

    private func usageScenarios(weeklyReset: Date) -> some View {
        let calendar = Calendar.current
        let dayBefore = calendar.date(byAdding: .day, value: -1, to: weeklyReset)
        let noonBefore = dayBefore.flatMap { calendar.date(bySettingHour: 12, minute: 0, second: 0, of: $0) }
        return VStack(alignment: .leading, spacing: 5 * displayScale) {
            Grid(alignment: .leading, horizontalSpacing: 9 * displayScale, verticalSpacing: 3 * displayScale) {
                GridRow {
                    Text("Usage rate")
                    Text("Reach zero")
                    if model.zeroTarget != nil { Text("Vs. target") }
                    Text("Change from usual")
                    Text("Time to redeem")
                }
                .fontWeight(.semibold)
                ForEach([0.5, 1, 1.5, 2] as [Double], id: \.self) { rate in
                    if let usualZero = model.projectedWeeklyZero, let zero = model.projectedWeeklyZero(atRateMultiple: rate) {
                        let margin = weeklyReset.timeIntervalSince(zero)
                        GridRow {
                            Text(rate == 1 ? "Usual pace" : "\(rate.formatted())× usual")
                            if margin > 0 {
                                Text(zero.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
                            } else {
                                Text("Refresh arrives first")
                            }
                            if let target = model.zeroTarget {
                                if margin <= 0 {
                                    Text("Misses target")
                                } else {
                                    // Compare at the same minute precision as the dates shown in the table.
                                    let minutes = Int(floor(target.timeIntervalSinceReferenceDate / 60))
                                        - Int(floor(zero.timeIntervalSinceReferenceDate / 60))
                                    if minutes == 0 {
                                        Text("At target")
                                    } else {
                                        let duration = Duration.seconds(abs(minutes) * 60)
                                            .formatted(.units(allowed: [.hours, .minutes], width: .narrow))
                                        Text("\(duration) \(minutes > 0 ? "early" : "late")")
                                    }
                                }
                            }
                            if rate == 1 {
                                Text("—")
                                    .accessibilityLabel("Usual pace baseline")
                            } else {
                                let difference = usualZero.timeIntervalSince(zero)
                                let duration = abs(difference) < 60 ? "<1m" : Duration.seconds(abs(difference))
                                    .formatted(.units(allowed: [.hours, .minutes], width: .narrow))
                                Text("\(duration) \(difference > 0 ? "earlier" : "later")")
                                    .help("Difference between projected zero times at this rate and your usual rate, assuming the allowance lasts until zero.")
                            }
                            if margin > 0 {
                                Text(Duration.seconds(margin).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
                            } else {
                                Text("None")
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            if let noonBefore, noonBefore > model.now,
               let needed = model.breakEvenRateMultiple(resumingAt: noonBefore) {
                let start = noonBefore.formatted(.dateTime.weekday(.wide).hour())
                Text("Wait until \(start)? It would take about \(needed.formatted(.number.precision(.fractionLength(1))))× your usual rate just to reach zero by the refresh.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 12 * displayScale))
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private func metrics(paceLabel: String, paceColor: Color) -> some View {
        PaceColumns {
            MetricView(label: "Usage left", value: model.usageRemainingPercentageText,
                       color: PaceColors.usage)
        } middle: {
            MetricView(label: model.timeRemainingLabel,
                       value: model.timeRemainingPercentageText,
                       color: PaceColors.time)
                .overlay(alignment: .leading) { metricDivider }
        } trailing: {
            MetricView(label: paceLabel, value: model.paceMetricValue ?? "—", color: paceColor)
                .overlay(alignment: .leading) { metricDivider }
        }
    }

    private var metricDivider: some View {
        Rectangle().fill(PaceColors.secondary.opacity(0.2)).frame(width: displayScale)
            .offset(x: -PaceMenuLayout.columnGap * displayScale / 2)
    }

    private func comparison(_ snapshot: PaceSnapshot) -> some View {
        let weeklyWindow = model.effectiveWeeklyWindow ?? snapshot.weeklyWindow
        return comparisonBars(budgetLeft: weeklyWindow.usageRemainingPercent,
                              timeLeft: weeklyWindow.timeRemainingPercent(at: model.now),
                              days: 7, description: model.timelineDescription,
                              remaining: comparisonAccessibilityValue(for: weeklyWindow))
    }

    private func comparisonBars(budgetLeft: Double, timeLeft: Double, days: Double,
                                resetMarker: (fraction: Double, label: String)? = nil, description: String, remaining: String) -> some View {
        let timelineProgress = WeeklyTimelineProgress(budgetLeft: budgetLeft, timeLeft: timeLeft)
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                isShowingWeeklyTimeline.toggle()
            }
        } label: {
            Group {
                if isShowingWeeklyTimeline {
                    WeeklyTimelineBar(progress: timelineProgress, dayCount: days, resetMarker: resetMarker)
                        .transition(.opacity)
                } else {
                    VStack(spacing: PaceMenuLayout.pairGap * displayScale) {
                        ComparisonBar(
                            value: budgetLeft,
                            color: PaceColors.usage
                        )
                        ComparisonBar(
                            value: timeLeft,
                            color: PaceColors.time
                        )
                    }
                    .transition(.opacity)
                }
            }
            .frame(height: (PaceMenuLayout.comparisonHeight + (isShowingWeeklyTimeline && resetMarker != nil ? 14 : 0)) * displayScale)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, PaceMenuLayout.barInset * displayScale)
        .help(
            isShowingWeeklyTimeline
                ? "Show remaining usage and time bars"
                : description
        )
        .accessibilityLabel(
            isShowingWeeklyTimeline
                ? description
                : "Usage and time remaining"
        )
        .accessibilityValue(
            isShowingWeeklyTimeline && model.plannedIdleSeconds == 0
                ? timelineProgress.accessibilityValue
                : remaining
        )
        .accessibilityHint(
            isShowingWeeklyTimeline
                ? "Shows the remaining usage and time bars"
                : description
        )
    }

    private func comparisonAccessibilityValue(for window: UsageWindow) -> String {
        let usageRemaining = percent(window.usageRemainingPercent, places: 0)
        let timeRemaining = model.timeRemainingPercentageText
        return "\(usageRemaining) usage remaining, \(timeRemaining) time remaining. \(model.timelineDescription)"
    }

    private func details(_: PaceSnapshot) -> some View {
        VStack(spacing: PaceMenuLayout.groupGap * displayScale) {
            if model.plannedIdleSeconds > 0 {
                PaceColumns { detailLabel("Planned idle") } middle: {
                    durationValue(model.plannedIdleFields)
                } trailing: { EmptyView() }
                PaceColumns { detailLabel("Active time left") } middle: {
                    durationValue(model.activeTimeRemainingFields)
                } trailing: { EmptyView() }
            }
            if model.allowancePlan == nil {
                if runoutPrecedesStoppage(runout: model.projectedRunoutAt, stoppage: model.stoppageEndsAt) {
                    runoutRow
                    paceTimeRow
                } else {
                    paceTimeRow
                    runoutRow
                }
            }
            ForEach(model.visibleResetCountdownTargets, id: \.date) { target in
                PaceColumns { detailLabel(resetLabel(for: target.kind)) } middle: {
                    durationValue(model.remainingTimeFields(until: target.date))
                } trailing: { detailTimestamp(target.date) }
            }
        }
    }

    @ViewBuilder private var paceTimeRow: some View {
        if let label = model.visiblePaceTimeLabel, let fields = model.paceTimeFields {
            PaceColumns {
                detailLabel(label == "Stoppage time"
                    ? (model.plannedIdleSeconds > 0 ? "Extra pause" : "Stop until") : label)
            } middle: { durationValue(fields) } trailing: { detailTimestamp(model.stoppageEndsAt) }
                .help(model.plannedIdleSeconds > 0
                    ? "Pace margin after excluding planned idle time. Extra pause is any additional break needed."
                    : "Pace margin compared with time remaining")
        }
    }

    @ViewBuilder private var runoutRow: some View {
        if let date = model.projectedRunoutAt, let fields = model.projectedRunoutCountdownFields {
            PaceColumns { detailLabel("Run out at") } middle: {
                durationValue(fields)
            } trailing: { detailTimestamp(date) }
                .help(model.plannedIdleSeconds > 0
                    ? "Assumes all planned idle time occurs before usage runs out, then consumption continues at the average rate since the week began."
                    : "Projected using the average consumption rate since the week began")
        }
    }

    private var usageCredits: some View {
        PaceColumns {
            VStack(spacing: PaceMenuLayout.groupGap * displayScale) {
                detailLabel(model.compactUsageCreditBalanceText.map { "\($0) credits" } ?? "Credits unavailable")
                if model.usageCreditReadingLabel == "Last known balance" {
                    PaceInkText(value: "Last known", font: .systemFont(ofSize: 11))
                        .foregroundStyle(PaceColors.secondary)
                }
            }
            .help("\(model.usageCreditReadingLabel): \(model.usageCreditBalanceText)")
        } middle: {
            if let date = model.creditExpirationAt { durationValue(model.remainingTimeFields(until: date)) }
        } trailing: {
            Button { isShowingCreditEditor = true } label: {
                if let date = model.creditExpirationAt {
                    detailTimestamp(date)
                } else {
                    PaceInkText(value: "Set expiration")
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit credit expiration date")
            .help(model.creditExpirationAt.map {
                "Expires at the start of the selected date: \($0.formatted(date: .complete, time: .complete))"
            } ?? "Set the credit expiration date")
        }
    }

    private func bankedReset(_ credit: RateLimitResetCredit) -> some View {
        PaceColumns { detailLabel("Banked reset") } middle: {
            if let date = credit.expiresAt { durationValue(model.remainingTimeFields(until: date)) }
            else { PaceInkText(value: "—") }
        } trailing: {
            if let date = credit.expiresAt { detailTimestamp(date) }
            else { PaceInkText(value: "No expiry reported", font: .systemFont(ofSize: 12))
                .foregroundStyle(PaceColors.secondary) }
        }
    }

    private var unavailable: some View {
        VStack(spacing: PaceMenuLayout.groupGap * displayScale) {
            if model.isRefreshing {
                Text("Reading Codex usage…")
                    .foregroundStyle(PaceColors.secondary)
            } else {
                Text("Usage unavailable")
                    .fontWeight(.medium)
                Text(model.errorMessage ?? "Refresh to try again.")
                    .font(Font.system(size: 12 * displayScale))
                    .foregroundStyle(PaceColors.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func versionStatus(presentsBuildDetails: Bool) -> some View {
        Button {
            isShowingBuildDetails.toggle()
            if isShowingBuildDetails { Task { await model.checkForUpdates() } }
        } label: {
            HStack(spacing: 8 * displayScale) {
                Text(model.appBuildInfo.version)
                Image(systemName: appUpdateStatusSymbol)
                    .foregroundStyle(appUpdateStatusColor)
            }
            .font(Font.system(size: 11 * displayScale))
            .foregroundStyle(PaceColors.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Build details and update check")
        .accessibilityLabel(
            "Codex Pace \(model.appBuildInfo.versionText), revision "
                + "\(model.appBuildInfo.shortRevision), \(model.appUpdateStatusText). Show build details."
        )
        .popover(isPresented: presentsBuildDetails ? $isShowingBuildDetails : .constant(false)) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Codex Pace \(model.appBuildInfo.version)")
                    .font(Font.system(size: 14, weight: .medium))
                Text("Build \(model.appBuildInfo.build) · \(model.appBuildInfo.shortRevision)")
                    .foregroundStyle(PaceColors.secondary)
                    .textSelection(.enabled)
                Button(model.appUpdateStatus == .checking ? "Checking…" : "Check for updates") {
                    Task { await model.checkForUpdates() }
                }
                .disabled(model.appUpdateStatus == .checking)
                Text(model.appUpdateStatusText)
                    .foregroundStyle(appUpdateStatusColor)
            }
            .font(Font.system(size: 12))
            .padding(16)
        }
    }

    private var appUpdateStatusSymbol: String {
        switch model.appUpdateStatus {
        case .latest:
            "checkmark.circle"
        case .notLatest:
            "arrow.down.circle.fill"
        case .developmentBuild:
            "hammer.circle.fill"
        case .failed:
            "exclamationmark.triangle.fill"
        case .notChecked, .checking:
            "arrow.clockwise.circle"
        }
    }

    private var appUpdateStatusColor: Color {
        switch model.appUpdateStatus {
        case .latest:
            PaceColors.success
        case .notLatest, .failed:
            PaceColors.warning
        case .notChecked, .checking, .developmentBuild:
            PaceColors.secondary
        }
    }

    private func percent(_ value: Double, places: Int) -> String {
        value.formatted(.number.precision(.fractionLength(places))) + "%"
    }

    private func resetLabel(for kind: ResetCountdownKind) -> String {
        switch kind {
        case .natural:
            "Reset at"
        case .manualEstimate:
            "Reset by (est.)"
        case .bankedResetExpiry:
            "Reset expires"
        }
    }

    private var expirationDetailsUnavailableText: String {
        let count = model.bankedResetCountWithoutDetails
        let noun = count == 1 ? "reset" : "resets"
        return "Expiration details unavailable for \(count) additional \(noun)."
    }

    private func detailLabel(_ text: String) -> some View {
        PaceInkText(value: text).foregroundStyle(Color.primary)
            .lineLimit(1)
    }

    private func durationValue(_ fields: DurationFields) -> some View {
        AlignedCountdown(fields: fields)
    }

    private func detailTimestamp(_ value: Date?) -> some View {
        Group {
            if let value {
                AlignedTimestamp(date: value)
            } else { PaceInkText(value: "") }
        }
        .font(PaceTypography.rowFont).foregroundStyle(Color.primary)
        .monospacedDigit().lineLimit(1)
        .help(value.map { $0.formatted(date: .complete, time: .complete) } ?? "")
    }

    private var headerColor: Color {
        guard let state = model.paceMetricState else { return PaceColors.secondary }
        return statusColor(state)
    }

    private var displayScale: CGFloat {
        scaleOverride ?? (isLargeDisplay ? 2 : 1)
    }

    private func statusColor(_ state: PaceState) -> Color {
        switch state {
        case .ahead, .onPace:
            PaceColors.success
        case .behind:
            PaceColors.warning
        }
    }
}

struct CreditExpirationEditor: View {
    @ObservedObject var model: PaceViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var dateText: String

    init(model: PaceViewModel) {
        self.model = model
        _dateText = State(initialValue: model.creditExpirationNote?.isoDate ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Expiration date").font(Font.system(size: 15, weight: .medium))
            TextField("Date (YYYY-MM-DD)", text: $dateText)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Expiration date, YYYY-MM-DD")
            Text("A manually entered date for some usage credits. Codex reports their total balance here, without individual expiration dates.")
                .font(Font.system(size: 12)).foregroundStyle(PaceColors.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if model.creditExpirationNote != nil {
                    Button("Remove expiration date", role: .destructive) {
                        model.removeCreditExpirationNote()
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if let note = CreditExpirationNote(dateText) {
                        model.setCreditExpirationNote(note)
                        dismiss()
                    }
                }
                .disabled(CreditExpirationNote(dateText) == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .font(Font.system(size: 13))
        .padding(20)
        .frame(width: 380)
    }
}

private struct ResetOverrideEditor: View {
    @ObservedObject var model: PaceViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedDate: Date

    init(model: PaceViewModel) {
        self.model = model
        let earliestDate = model.now.addingTimeInterval(60)
        let initialDate = model.manualResetAt
            ?? model.snapshot?.weeklyWindow.resetsAt
            ?? model.now.addingTimeInterval(3_600)
        _selectedDate = State(initialValue: max(earliestDate, initialDate))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Reset estimate")
                .font(Font.system(size: 15, weight: .medium))

            Text("Use this for a one-off reset expected before Codex's reported seven-day window ends.")
                .font(Font.system(size: 13))
                .foregroundStyle(PaceColors.secondary)
                .fixedSize(horizontal: false, vertical: true)

            DatePicker(
                "Estimated reset by",
                selection: $selectedDate,
                in: model.now.addingTimeInterval(60)...,
                displayedComponents: [.date, .hourAndMinute]
            )

            if let reportedResetAt = model.snapshot?.weeklyWindow.resetsAt {
                LabeledContent("Codex reports") {
                    Text(reportedResetAt.formatted(date: .abbreviated, time: .shortened))
                        .monospacedDigit()
                }
                .font(Font.system(size: 13))
            }

            Text("Time left, bars and pace target the earliest of this estimate, a banked reset expiration, or the weekly reset. Percentages use a seven-day scale. Times use this Mac's time zone.")
                .font(Font.system(size: 12))
                .foregroundStyle(PaceColors.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                if model.isManualResetActive {
                    Button("Remove estimate", role: .destructive) {
                        model.clearManualReset()
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                Button("Save") {
                    model.setManualResetAt(dateRoundedToMinute(selectedDate))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .font(Font.system(size: 13))
        .padding(20)
        .frame(width: 390)
    }

    private func dateRoundedToMinute(_ date: Date) -> Date {
        let components = Calendar.current.dateComponents(
            [.calendar, .timeZone, .year, .month, .day, .hour, .minute],
            from: date
        )
        return Calendar.current.date(from: components) ?? date
    }
}

public struct PaceContentSizeKey: PreferenceKey {
    public static let defaultValue: CGSize = .zero
    public static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next.width > 0, next.height > 0 {
            value = next
        }
    }
}

struct PaceNaturalMeasurement: Equatable {
    var size: CGSize = .zero
    var hasReading = false
}

struct PaceNaturalContentSizeKey: PreferenceKey {
    static let defaultValue = PaceNaturalMeasurement()
    static func reduce(value: inout PaceNaturalMeasurement, nextValue: () -> PaceNaturalMeasurement) {
        let next = nextValue()
        if next.size.width > 0, next.size.height > 0 { value = next }
    }
}

// Measure the full content independently of the current window proposal. Grow
// with disclosure rows, then scroll once the display's available height is used.
private struct BoundedContentLayout: Layout {
    let maximumHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let natural = subviews[0].sizeThatFits(.unspecified)
        return CGSize(width: natural.width, height: min(natural.height, maximumHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: .unspecified)
        subviews[1].place(at: bounds.origin, anchor: .topLeading,
                          proposal: ProposedViewSize(bounds.size))
    }
}

struct DurationDisplay {
    let days: String?
    let hours: String?
    let minutes: String?
    let seconds: String
    let accessibilityLabel: String

    var compactText: String {
        [days, hours, minutes, seconds].compactMap { $0 }.joined(separator: " ")
    }

    init(fields: DurationFields) {
        days = fields.days > 0 ? "\(fields.days)d" : nil
        hours = fields.days > 0 || fields.hours > 0 ? "\(fields.hours)h" : nil
        minutes = fields.days > 0 || fields.hours > 0 || fields.minutes > 0
            ? "\(fields.minutes)m"
            : nil
        seconds = "\(fields.seconds)s"

        let dayText = fields.days > 0 ? "\(fields.days) days" : nil
        let hourText = fields.days > 0 || fields.hours > 0
            ? "\(fields.hours) hours"
            : nil
        let minuteText = fields.days > 0 || fields.hours > 0 || fields.minutes > 0
            ? "\(fields.minutes) minutes"
            : nil
        accessibilityLabel = [
            dayText,
            hourText,
            minuteText,
            "\(fields.seconds) seconds",
        ]
        .compactMap { $0 }
        .joined(separator: ", ")
    }
}

struct PaceColumns<Leading: View, Middle: View, Trailing: View>: View {
    @Environment(\.paceContentScale) private var scale
    let leading: Leading
    let middle: Middle
    let trailing: Trailing

    init(@ViewBuilder leading: () -> Leading, @ViewBuilder middle: () -> Middle,
         @ViewBuilder trailing: () -> Trailing) {
        self.leading = leading(); self.middle = middle(); self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: PaceMenuLayout.columnGap * scale) {
            ZStack(alignment: Alignment(horizontal: .center, vertical: .firstTextBaseline)) {
                Color.clear.frame(width: 0, height: 0); leading
            }
                .frame(width: PaceMenuLayout.labelWidth * scale)
            ZStack(alignment: Alignment(horizontal: .center, vertical: .firstTextBaseline)) {
                Color.clear.frame(width: 0, height: 0); middle
            }
                .frame(width: PaceMenuLayout.countdownWidth * scale)
            ZStack(alignment: Alignment(horizontal: .center, vertical: .firstTextBaseline)) {
                Color.clear.frame(width: 0, height: 0); trailing
            }
                .frame(width: PaceMenuLayout.dateWidth * scale)
        }
        .frame(minHeight: PaceMenuLayout.rowHeight * scale)
    }
}

/// Center the common h/m/s block; the optional day prefix never shifts its unit columns.
struct AlignedCountdown: View {
    @Environment(\.paceContentScale) private var scale
    let fields: DurationFields

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: PaceMenuLayout.durationGap * scale) {
            part(String(fields.hours), unit: "h")
                .opacity(display.hours == nil ? 0 : 1)
            part(String(fields.minutes), unit: "m")
                .opacity(display.minutes == nil ? 0 : 1)
            part(String(fields.seconds), unit: "s")
        }
        .overlay(alignment: .leading) {
            if fields.days > 0 {
                part(String(fields.days), unit: "d")
                    .offset(x: -(PaceMenuLayout.durationPartWidth + PaceMenuLayout.durationGap) * scale)
            }
        }
        .offset(x: PaceMenuLayout.countdownOffset * scale)
        .font(PaceTypography.rowFont).monospacedDigit().lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(display.accessibilityLabel)
    }

    private var display: DurationDisplay { DurationDisplay(fields: fields) }
    private func part(_ number: String, unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            // Reserve both digit positions without displaying a leading zero.
            PaceInkText(value: number, monospacedDigits: true).fixedSize()
                .frame(width: PaceMenuLayout.durationNumberWidth * scale, alignment: .trailing)
            PaceInkText(value: unit).frame(width: PaceMenuLayout.durationUnitWidth * scale, alignment: .leading)
        }
    }
}

private struct MetricView: View {
    @Environment(\.paceContentScale) private var scale
    let label: String
    let value: String
    let color: Color

    var body: some View {
        VStack(spacing: PaceMenuLayout.pairGap * scale) {
            PaceInkText(value: value, font: PaceTypography.metricNativeFont(size: 34), tracking: 0.5,
                        lineReference: PaceTypography.metricLineReference)
                .foregroundStyle(color)
            Text(label.lowercased()).font(.system(size: 10 * scale, weight: .medium)).foregroundStyle(color)
                // Keep the preset's original line box as native font leading changes with size.
                .frame(height: 13 * scale)
                .padding(.horizontal, 7 * scale).padding(.vertical, 2 * scale)
                .background(Capsule().fill(color.opacity(0.17)))
        }
        .frame(maxWidth: .infinity)
    }
}

enum ComparisonBarGeometry {
    static let segmentCount = 50

    static func ticks(width: CGFloat, pixelScale: CGFloat) -> [CGFloat] {
        let scale = max(1, pixelScale)
        return (1..<segmentCount).map { index in
            (floor(width * CGFloat(index) / CGFloat(segmentCount) * scale) + 0.5) / scale
        }
    }
}

private struct ComparisonBar: View {
    @Environment(\.paceContentScale) private var scale
    @Environment(\.displayScale) private var backingScale

    let value: Double
    let color: Color

    var body: some View {
        Group {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.quaternary)
                    Capsule()
                        .fill(color)
                        .frame(width: proxy.size.width * min(100, max(0, value)) / 100)
                    Canvas { context, size in
                        let pixelScale = max(1, backingScale)
                        let fillWidth = size.width * min(100, max(0, value)) / 100

                        for x in ComparisonBarGeometry.ticks(width: size.width, pixelScale: pixelScale) {
                            let tickColor: Color = x <= fillWidth
                                ? .black
                                : .white.opacity(0.85)
                            var path = Path()
                            path.move(to: CGPoint(x: x, y: 0))
                            path.addLine(to: CGPoint(x: x, y: size.height))
                            context.stroke(
                                path,
                                with: .color(tickColor),
                                lineWidth: 1 / pixelScale
                            )
                        }
                    }
                    .mask(Capsule())
                }
            }
            .frame(height: PaceMenuLayout.barHeight * scale)
        }
    }
}

struct WeeklyTimelineProgress: Equatable {
    let usageUsedFraction: Double
    let elapsedFraction: Double

    init(window: UsageWindow, at date: Date) {
        self.init(budgetLeft: window.usageRemainingPercent, timeLeft: window.timeRemainingPercent(at: date))
    }

    init(budgetLeft: Double, timeLeft: Double) {
        usageUsedFraction = Self.clamp(1 - budgetLeft / 100)
        elapsedFraction = Self.clamp(1 - timeLeft / 100)
    }

    var accessibilityValue: String {
        let usage = Int((usageUsedFraction * 100).rounded())
        let elapsed = Int((elapsedFraction * 100).rounded())
        return "\(usage)% usage consumed, \(elapsed)% of the window elapsed"
    }

    private static func clamp(_ value: Double) -> Double {
        min(1, max(0, value))
    }
}

struct WeeklyTimelineBar: View {
    @Environment(\.paceContentScale) private var scale

    let progress: WeeklyTimelineProgress
    var dayCount: Double = 7
    var resetMarker: (fraction: Double, label: String)? = nil

    var body: some View {
        VStack(spacing: 2 * scale) {
            if let resetMarker {
                GeometryReader { proxy in
                    Text(resetMarker.label)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .font(.system(size: 10 * scale, weight: .semibold))
                        .frame(width: proxy.size.width * resetMarker.fraction, alignment: .trailing)
                }
                .frame(height: 12 * scale)
            }
            GeometryReader { proxy in
                let weeklyWidth = proxy.size.width * (resetMarker?.fraction ?? 1)
                let usageWidth = weeklyWidth * progress.usageUsedFraction
                let markerX = weeklyWidth * progress.elapsedFraction

                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2 * scale)
                        .fill(.quaternary)
                    Rectangle()
                        .fill(PaceColors.usage)
                        .frame(width: usageWidth)
                    Canvas { context, size in
                        let dayWidth = size.width / max(1, dayCount)

                        for day in 1..<max(1, Int(ceil(dayCount))) {
                            let x = dayWidth * Double(day)
                            var divider = Path()
                            divider.move(to: CGPoint(x: x, y: 0))
                            divider.addLine(to: CGPoint(x: x, y: size.height))
                            context.stroke(
                                divider,
                                with: .color(.primary.opacity(0.45)),
                                lineWidth: 0.5 * scale
                            )
                        }

                    }
                    if let resetMarker {
                        let resetX = proxy.size.width * resetMarker.fraction
                        Rectangle()
                            .fill(PaceColors.time.opacity(0.22))
                            .frame(width: proxy.size.width - resetX)
                            .offset(x: resetX)
                        Rectangle()
                            .fill(PaceColors.time)
                            .frame(width: 2 * scale)
                            .position(x: resetX, y: proxy.size.height / 2)
                    }
                    RoundedRectangle(cornerRadius: 2 * scale)
                        .strokeBorder(.primary.opacity(0.22), lineWidth: 0.5 * scale)
                }
                .clipShape(RoundedRectangle(cornerRadius: 2 * scale))
                .overlay {
                    TimelineDiamond()
                        .fill(.black)
                        .overlay { TimelineDiamond().stroke(.white, lineWidth: 0.75 * scale) }
                        .frame(width: 7 * scale, height: 7 * scale)
                        .position(x: markerX, y: proxy.size.height / 2)
                }
            }
        }
    }
}

private struct TimelineDiamond: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            path.closeSubpath()
        }
    }
}
