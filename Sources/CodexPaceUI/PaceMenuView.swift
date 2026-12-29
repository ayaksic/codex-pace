import AppKit
import CodexPaceCore
import SwiftUI

func runoutPrecedesStoppage(runout: Date?, stoppage: Date?) -> Bool {
    guard let runout, let stoppage else { return false }
    return runout < stoppage
}

// Forward clock and model changes only to visible dashboard views.
// Publishing visibility also refreshes a restored window with the latest values.
@MainActor
final class DashboardUpdates: ObservableObject {
    @Published var visible = true

    func modelChanged() {
        if visible { objectWillChange.send() }
    }
}

extension View {
    @MainActor
    func dashboardUpdates(_ model: PaceViewModel, _ updates: DashboardUpdates) -> some View {
        onReceive(model.objectWillChange) { updates.modelChanged() }
            .background {
                if model.hasLiveClock {
                    WindowVisibility(visible: Binding(get: { updates.visible }, set: { updates.visible = $0 }))
                }
            }
    }
}

public struct PaceMenuView: View {
    let model: PaceViewModel
    @StateObject private var updates = DashboardUpdates()
    @Binding private var isLargeDisplay: Bool
    @State private var isChoosingSyncSettings = false
    @State private var isShowingCreditEditor = false
    @State private var isShowingBuildDetails = false
    @State private var isShowingResetEditor = false
    @State private var isShowingIdleEditor = false
    @State private var navigation: PaceNavigation
    private var comparisonMode: PaceComparisonMode { navigation.current }
    @State private var showsWorkload = false
    @State private var history: WeeklyUsageHistory?
    @State private var comparison: HistoryComparison?
    @FocusState private var patternsFocused: Bool
    @State private var showsPatterns = false
    @State private var showsForecast = false
    private let usesSessionLogs: Bool
    private let popOutAction: (() -> Void)?
    private let maximumHeight: CGFloat
    private let scaleOverride: CGFloat?

    public init(
        model: PaceViewModel,
        isLargeDisplay: Binding<Bool>? = nil,
        showsWeeklyTimelineInitially: Bool = false,
        maximumHeight: CGFloat = .infinity,
        displayScale: CGFloat? = nil,
        initialComparison: PaceComparisonMode? = nil,
        fixedHistory: WeeklyUsageHistory? = nil,
        popOutAction: (() -> Void)? = nil
    ) {
        self.model = model
        self._isLargeDisplay = isLargeDisplay ?? .constant(false)
        let initialMode = initialComparison ?? model.launchComparison(timeline: showsWeeklyTimelineInitially)
        self._navigation = State(initialValue: PaceNavigation(initial: initialMode, spending: model.showsCreditTimeline))
        self._history = State(initialValue: fixedHistory)
        if let fixedHistory, let window = model.snapshot?.weeklyWindow {
            self._comparison = State(initialValue: HistoryComparison(history: fixedHistory, window: window, asOf: model.snapshot?.fetchedAt, workload: model.pacingWorkload))
        }
        self.usesSessionLogs = fixedHistory == nil
        self.popOutAction = popOutAction
        self.maximumHeight = maximumHeight
        self.scaleOverride = displayScale
    }

    private struct HistoryRequest: Equatable {
        let mode: PaceComparisonMode
        let reset: Date?
        let account: String?
        let revision: Int
    }

    public var body: some View {
        responsiveContent
            .dashboardUpdates(model, updates)
            .fixedSize(horizontal: false, vertical: true)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: PaceContentSizeKey.self, value: geometry.size)
                }
            }
            .onChange(of: model.showsCreditTimeline) { spending in
                navigation.spendingChanged(spending)
            }
            .task(id: HistoryRequest(mode: comparisonMode, reset: model.snapshot?.weeklyWindow.resetsAt,
                                     account: model.snapshot?.accountID, revision: model.combinedRevision)) {
                guard usesSessionLogs, model.snapshot != nil, comparisonMode == .history else { return }
                while !Task.isCancelled {
                    do {
                        let reader = SessionHistoryReader.history
                        let workload = model.pacingWorkload
                        let updated: WeeklyUsageHistory
                        if let shared = model.combined {
                            updated = shared.weekly
                        } else {
                            updated = try await reader.load(asOf: model.now, accountID: model.snapshot?.accountID)
                        }
                        try Task.checkCancellation()
                        let window = model.snapshot?.weeklyWindow
                        let readingDate = model.snapshot?.fetchedAt
                        let aligned = await Task.detached(priority: .utility) {
                            window.map { HistoryComparison(history: updated, window: $0, asOf: readingDate, workload: workload) }
                        }.value
                        try Task.checkCancellation()
                        history = updated
                        comparison = aligned
                        try await Task.sleep(for: .seconds(60))
                    } catch { return }
                }
            }
            .popover(isPresented: $showsForecast) {
                if let snapshot = model.snapshot {
                    let chart = WeeklyHistoryChart(history: history, snapshot: snapshot, model: model, scale: displayScale,
                                                   stopUntil: showsStopUntil ? model.stoppageEndsAt : nil,
                                                   comparison: comparison?.reset == snapshot.weeklyWindow.resetsAt ? comparison : nil)
                    ForecastDetails(chart: chart)
                        .onExitCommand { showsForecast = false }
                }
            }
            .sheet(isPresented: $isChoosingSyncSettings) {
                SettingsConflictView(model: model)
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
            BoundedContentLayout(maximumHeight: maximumHeight, fillsHeight: scaleOverride != nil && model.snapshot != nil) {
                // The measurement copy must never share presentation ownership
                // with the visible copy: dismissing its hidden popover also
                // dismissed the real popover on the next model/timer update.
                scaledContent(presentsBuildDetails: false).hidden().accessibilityHidden(true)
                ScrollView(.vertical) {
                    scaledContent(presentsBuildDetails: true, targetHeight: maximumHeight)
                }
            }
        }
    }

    private func scaledContent(presentsBuildDetails: Bool, targetHeight: CGFloat? = nil) -> some View {
        let fittingHistory = fillsDashboardWindow && comparisonMode == .history
        // Keep the natural measurement for preset sizing. Fit the visible rows
        // to the actual viewport, including when macOS owns the full-screen frame.
        let fitRows = scaleOverride != nil && targetHeight != nil && !fillsDashboardWindow && model.snapshot != nil
        let margin = (fittingHistory || fitRows ? PaceMenuLayout.creditChartGap : PaceMenuLayout.groupGap) * displayScale
        return Group {
            if fillsDashboardWindow || fitRows, let snapshot = model.snapshot {
                DashboardWindowLayout(scale: displayScale,
                                      targetHeight: targetHeight.map { $0 - 2 * margin }, fitsHistory: fittingHistory, fitRows: fitRows) {
                    toolbar(presentsBuildDetails: presentsBuildDetails)
                    metrics(snapshot)
                    comparisonControl(snapshot)
                    summaryRows
                }
            } else {
                VStack(spacing: margin) {
                    toolbar(presentsBuildDetails: presentsBuildDetails)
                    VStack(spacing: comparisonGap * displayScale) {
                        if let snapshot = model.snapshot {
                            metrics(snapshot)
                            comparisonControl(snapshot)
                        } else {
                            unavailable
                        }
                        VStack(spacing: summaryRowGap * displayScale) {
                            summaryRows
                        }
                    }
                }
            }
        }
        .font(.system(size: 13 * displayScale))
        .padding(.horizontal, PaceMenuLayout.horizontalPadding * displayScale)
        .padding(.vertical, margin)
        .frame(width: PaceMenuLayout.width * displayScale)
        .environment(\.paceContentScale, displayScale)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            if !presentsBuildDetails || maximumHeight.isInfinite {
                GeometryReader { geometry in
                    // Scale the same whole-point height as the standard window so
                    // fractional text heights don't shift a row refit at 2×.
                    let height = ceil(geometry.size.height / displayScale) * displayScale
                    let size = CGSize(width: geometry.size.width, height: height)
                    Color.clear.preference(key: PaceNaturalContentSizeKey.self,
                        value: PaceNaturalMeasurement(size: size, hasReading: model.snapshot != nil))
                }
            }
        }
    }

    private var fillsDashboardWindow: Bool {
        scaleOverride != nil && maximumHeight.isFinite && model.snapshot != nil &&
            (comparisonMode == .creditConsumption || comparisonMode == .history)
    }

    private func toolbar(presentsBuildDetails: Bool) -> some View {
        PaceToolbarLayout(opticalInset: 1.25 * displayScale) {
            header(presentsBuildDetails: presentsBuildDetails)
                // Native symbol bounds can round up at larger sizes.
                .frame(height: 16 * displayScale)
        }
    }

    @ViewBuilder private func comparisonControl(_ snapshot: PaceSnapshot) -> some View {
        if #available(macOS 15, *) {
            comparison(snapshot).allowsWindowActivationEvents(false)
        } else {
            comparison(snapshot)
        }
    }

    private var summaryRowGap: CGFloat {
        comparisonMode == .creditConsumption ? PaceMenuLayout.creditRowGap : PaceMenuLayout.groupGap
    }

    private var comparisonGap: CGFloat {
        comparisonMode == .creditConsumption ? PaceMenuLayout.creditChartGap : PaceMenuLayout.groupGap
    }

    @ViewBuilder private var summaryRows: some View {
        if !model.syncConflicts.isEmpty {
            Button("Choose settings to sync") { isChoosingSyncSettings = true }
        }
        if comparisonMode != .history || model.snapshot == nil {
            if let snapshot = model.snapshot { details(snapshot) }
            ForEach(model.visibleExpirationRows) { row in
                switch row {
                case .apiCredits: apiCredits
                case .usageCredits: usageCredits
                case .bankedReset(let credit): bankedReset(credit)
                }
            }
        }
        if model.bankedResetCountWithoutDetails > 0 {
            Text(expirationDetailsUnavailableText)
                .font(.system(size: 12 * displayScale)).foregroundStyle(PaceColors.secondary)
                .frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func header(presentsBuildDetails: Bool) -> some View {
        let gap = 5 * displayScale
        let layoutWidth: CGFloat = 76
        return HStack(spacing: gap) {
            HStack(spacing: gap) {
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
                Button { APICreditPanel.shared.show(model: model) } label: {
                    Image(systemName: "dollarsign.circle")
                }
                .buttonStyle(.plain)
                .help("Update API credit balance and expiration")
                .accessibilityLabel("Update API credit balance")
                versionStatus(presentsBuildDetails: presentsBuildDetails)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10 * displayScale) {
                Group {
                    if comparisonMode == .history { forecastButton }
                    else { timelineControl }
                }
                .frame(width: layoutWidth * displayScale, alignment: .trailing)
                if model.snapshot != nil {
                    Button { navigation.toggle() } label: {
                        HStack(spacing: 3 * displayScale) {
                            Text(navigation.title)
                            Image(systemName: "arrow.left.arrow.right").imageScale(.small)
                        }
                        .font(.system(size: 11 * displayScale, weight: .medium))
                        .frame(width: 68 * displayScale, height: 15 * displayScale)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(navigation.action)
                    .accessibilityLabel(navigation.action)
                }
                if comparisonMode != .history {
                    Button("Workload") { showsWorkload.toggle() }
                        .font(.system(size: 11 * displayScale, weight: .medium))
                        .buttonStyle(.plain)
                        .frame(width: layoutWidth * displayScale, alignment: .leading)
                        .help("Token activity and usage history")
                        .popover(isPresented: presentsBuildDetails ? $showsWorkload : .constant(false)) {
                            WorkloadPanel(model: model)
                                .font(.body).frame(width: 452, alignment: .leading).padding(18)
                                .onExitCommand { showsWorkload = false }
                        }
                } else {
                    HStack(spacing: 10 * displayScale) {
                        Button { showsPatterns.toggle() } label: {
                            Text("Patterns").fixedSize()
                                .font(.system(size: 11 * displayScale, weight: .medium))
                                .frame(height: 15 * displayScale)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .frame(width: layoutWidth * displayScale, alignment: .leading)
                        .focused($patternsFocused)
                        .onChange(of: showsPatterns) { open in
                            if !open && presentsBuildDetails { patternsFocused = true }
                        }
                        .help("Usage patterns and next six hours")
                        .accessibilityLabel("Usage patterns")
                        .popover(isPresented: presentsBuildDetails ? $showsPatterns : .constant(false)) {
                            if let snapshot = model.snapshot, let history {
                                UsagePatternsView(history: history, snapshot: snapshot, model: model,
                                                  comparison: comparison?.reset == snapshot.weeklyWindow.resetsAt ? comparison : nil)
                                    .onExitCommand { showsPatterns = false }
                            } else {
                                Text("Loading local readings…").padding()
                            }
                        }
                    }
                }
            }
            .fixedSize()
            HStack(spacing: gap) {
                if let snapshot = model.snapshot {
                    UsageFreshness(snapshot: snapshot, model: model).headerLabel(history: comparisonMode == .history)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .font(.system(size: 10 * displayScale))
                }
                RefreshDial(model: model, scale: displayScale, updates: updates)
                if let popOutAction {
                    Button(action: popOutAction) {
                        Image(systemName: "macwindow")
                    }
                    .buttonStyle(.plain)
                    .help("Open Codex Pace window")
                    .accessibilityLabel("Open Codex Pace window")
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, PaceMenuLayout.barInset * displayScale)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func metrics(_ snapshot: PaceSnapshot) -> some View {
        if comparisonMode == .creditConsumption || model.currentCreditGauges != nil {
            creditMetrics(model.currentCreditGauges)
        } else {
            let forecast = comparisonMode == .history ? model.historyForecast(using: comparison) : nil
            AllowanceGaugeRow(snapshot: snapshot, model: model, scale: displayScale, forecast: forecast, horizontal: comparisonMode == .history)
                .help(forecast?.help ?? "\(model.paceText)\n\(model.paceBadgeHelp)")
        }
    }

    private func creditMetrics(_ reading: CreditGaugeReading?) -> some View {
        let samples = model.creditGaugeHistory + (reading.map { [$0] } ?? [])
        let peakRate = samples.map(\.rate).max() ?? 0
        let minute = reading.map { NSDecimalNumber(decimal: $0.minute).doubleValue }
        let peakMinute = NSDecimalNumber(decimal: samples.map(\.minute).max() ?? 0).doubleValue
        let previous = model.previousCreditGauges
        let previousMinute = previous.map { NSDecimalNumber(decimal: $0.minute).doubleValue }
        let history = model.creditConsumptionHistory
        let collectionRunway = reading == nil ? nil : history.latestCollection.flatMap(model.lastCollectionCreditRunwayFields(spent:))
        let collectionRate = reading == nil ? nil : history.latestCollection.map(CreditConsumptionHistory.creditsPerMinute)
        let collectionPeak = history.peakCollection.map(CreditConsumptionHistory.creditsPerMinute)
        let previousCollectionRate = history.previousCollection.map(CreditConsumptionHistory.creditsPerMinute)
        let rollingRunway = model.creditRunwayFields.map { DurationDisplay(fields: $0, omitSecondsWithHours: true) }
        return HStack(spacing: 0) {
            CreditDial(label: "Credits/min", window: "15s",
                       value: collectionRate.map { $0.formatted(CreditGaugeChange.rateStyle($0)) } ?? "No sample",
                       change: collectionRate.flatMap { .rate($0, from: previousCollectionRate) },
                       runway: collectionRunway.map { DurationDisplay(fields: $0, omitSecondsWithHours: true) },
                       peak: collectionPeak.map { $0.formatted(CreditGaugeChange.rateStyle($0)) } ?? "—",
                       current: collectionRate, maximum: collectionPeak ?? 0, color: PaceColors.usage,
                       detail: "Credits per minute at the pace of the latest 15-second collection period.")
            creditColumnDivider
            CreditDial(label: "Credits last min", window: "1m",
                       value: minute.map { $0.formatted(CreditGaugeChange.rateStyle($0)) } ?? "No sample",
                       change: minute.flatMap { .rate($0, from: previousMinute) },
                       runway: model.lastMinuteCreditRunwayFields.map { DurationDisplay(fields: $0, omitSecondsWithHours: true) },
                       peak: peakMinute.formatted(CreditGaugeChange.rateStyle(peakMinute)),
                       current: minute, maximum: peakMinute, color: PaceColors.usage,
                       detail: "Credits in balance drops recorded in the latest 60 seconds.")
            creditColumnDivider
            CreditDial(label: "Credits/min", window: "10m",
                       value: reading.map { $0.rate.formatted(CreditGaugeChange.rateStyle($0.rate)) } ?? "No sample",
                       change: reading.flatMap { .rate($0.rate, from: previous?.rate) },
                       runway: rollingRunway, runwayIsEarly: model.creditRunwayIsEarly,
                       peak: peakRate.formatted(CreditGaugeChange.rateStyle(peakRate)),
                       current: reading?.rate, maximum: peakRate, color: PaceColors.usage,
                       detail: "\(model.creditRateBasis). \(history.summary)")
            creditColumnDivider
            if comparisonMode == .creditConsumption {
                creditNumberCard(label: "Credits left", value: model.compactUsageCreditBalanceText ?? "—",
                                 color: PaceColors.usage)
                    .help("\(model.usageCreditReadingLabel): \(model.usageCreditBalanceText)")
            } else {
                creditNumberCard(label: model.timeRemainingLabel, value: model.creditCardTimeRemainingPercentageText,
                                 color: PaceColors.time, rollingWeek: model.creditCardRollingWeekWindow)
            }
        }
        .padding(.vertical, 5 * displayScale)
        .background(RoundedRectangle(cornerRadius: 8 * displayScale).fill(Color.primary.opacity(0.035)))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var creditColumnDivider: some View {
        Rectangle().fill(PaceColors.secondary.opacity(0.18))
            .frame(width: displayScale, height: 38 * displayScale)
            .accessibilityHidden(true)
    }

    private func creditNumberCard(label: String, value: String, color: Color, rollingWeek: UsageWindow? = nil) -> some View {
        CreditMetricCard(value: value, spacing: 2.25, opticalOffset: 0.875, rollingWeek: rollingWeek) {
            Text(label)
                .font(.system(size: 11 * displayScale, weight: .medium))
                .foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func comparison(_ snapshot: PaceSnapshot) -> some View {
        if comparisonMode == .upcomingDates {
            let schedule = UpcomingDateSchedule(model: model)
            UpcomingDatesChart(schedule: schedule, scale: displayScale) {
                APICreditPanel.shared.show(model: model)
            }
            .padding(.horizontal, PaceMenuLayout.barInset * displayScale)
        } else if comparisonMode == .history {
            let aligned = comparison?.reset == snapshot.weeklyWindow.resetsAt ? comparison : nil
            let chart = WeeklyHistoryChart(history: history, snapshot: snapshot, model: model, scale: displayScale,
                                           stopUntil: showsStopUntil ? model.stoppageEndsAt : nil, comparison: aligned)
            chart.dashboard(showForecast: { showsForecast = true }) {
                historyCountdowns
            }
        } else if comparisonMode == .creditConsumption {
            CreditConsumptionChart(history: model.creditConsumptionHistory, scale: displayScale)
                .padding(.horizontal, PaceMenuLayout.barInset * displayScale)
        } else {
            usageComparison(snapshot)
        }
    }

    private var timelineControl: some View {
        Menu {
            ForEach(PaceComparisonMode.timelineOptions(spending: model.showsCreditTimeline), id: \.self) { choice in
                Button(choice.title) { navigation.select(choice) }
            }
        } label: {
            menuTitle(comparisonMode.title)
                .padding(.horizontal, 5 * displayScale)
                .background(Color.primary.opacity(0.07), in: Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Timeline layout, \(comparisonMode.title)")
    }

    private var forecastButton: some View {
        Button("Forecast") { showsForecast = true }
            .font(.system(size: 11 * displayScale, weight: .medium))
            .buttonStyle(.plain)
            .disabled(model.snapshot == nil)
            .accessibilityLabel("Forecast details")
            .help(model.historyForecast(using: comparison) == nil
                  ? "All hours count until enough history is available for Adaptive pacing."
                  : "Adaptive pacing weights hours by past usage.")
    }

    private func menuTitle(_ title: String) -> some View {
        HStack(spacing: 3 * displayScale) {
            Text(title)
            Image(systemName: "chevron.down").imageScale(.small)
        }
        .font(.system(size: 11 * displayScale, weight: .medium))
        .frame(height: 15 * displayScale)
    }

    private func usageComparison(_ snapshot: PaceSnapshot) -> some View {
        let weeklyWindow = model.effectiveWeeklyWindow ?? snapshot.weeklyWindow
        let timelineProgress = WeeklyTimelineProgress(
            window: weeklyWindow,
            at: model.now
        )
        return Group {
            if comparisonMode == .timeline {
                VStack(spacing: 0) {
                    HStack {
                        Text("● \(Int((timelineProgress.usageUsedFraction * 100).rounded()))% used").foregroundStyle(PaceColors.usage)
                        Spacer()
                        Text("◆ Now · \(Int((timelineProgress.elapsedFraction * 100).rounded()))% elapsed").foregroundStyle(.primary)
                    }
                    .font(.system(size: 10 * displayScale))
                    WeeklyTimelineBar(progress: timelineProgress)
                }
                .transition(.opacity)
            } else {
                VStack(spacing: PaceMenuLayout.pairGap * displayScale) {
                    HStack(spacing: 4 * displayScale) {
                        ComparisonBar(
                            value: weeklyWindow.usageRemainingPercent,
                            color: PaceColors.usage
                        )
                        Text("Usage left").font(.system(size: 10 * displayScale)).frame(width: 56 * displayScale, height: PaceMenuLayout.barHeight * displayScale, alignment: .leading)
                    }
                    HStack(spacing: 4 * displayScale) {
                        ComparisonBar(
                            value: weeklyWindow.timeRemainingPercent(at: model.now),
                            color: PaceColors.time
                        )
                        Text("Time left").font(.system(size: 10 * displayScale)).frame(width: 56 * displayScale, height: PaceMenuLayout.barHeight * displayScale, alignment: .leading)
                    }
                }
                .transition(.opacity)
            }
        }
        .frame(height: PaceMenuLayout.comparisonHeight * displayScale)
        .accessibilityElement(children: .ignore)
        .padding(.horizontal, PaceMenuLayout.barInset * displayScale)
        .accessibilityLabel(comparisonMode == .timeline ? model.timelineDescription : "Usage and time remaining")
        .accessibilityValue(
            comparisonMode == .timeline && model.plannedIdleSeconds == 0
                ? timelineProgress.accessibilityValue : comparisonAccessibilityValue(for: weeklyWindow))
    }

    private func comparisonAccessibilityValue(for window: UsageWindow) -> String {
        let usageRemaining = percent(window.usageRemainingPercent, places: 0)
        let timeRemaining = model.timeRemainingPercentageText
        return "\(usageRemaining) usage remaining, \(timeRemaining) time remaining. \(model.timelineDescription)"
    }

    private var historyCountdowns: some View {
        VStack(spacing: 3 * displayScale) {
            if model.plannedIdleSeconds > 0 {
                historyItem("Planned idle", fields: model.plannedIdleFields)
                let active = model.historyForecast(using: comparison).map {
                    model.remainingTimeFields(until: model.now.addingTimeInterval($0.remaining))
                } ?? model.activeTimeRemainingFields
                historyItem("Active time left", fields: active)
            }
            if model.historyForecast(using: comparison) == nil, !showsStopUntil,
               let label = model.visiblePaceTimeLabel, let fields = model.paceTimeFields {
                historyItem(label == "Stoppage time" ? "Extra pause" : label,
                            fields: fields, date: model.stoppageEndsAt)
            }
            ForEach(model.visibleResetCountdownTargets, id: \.date) { target in
                historyItem(resetLabel(for: target.kind), date: target.date)
            }
            ForEach(model.visibleExpirationRows) { row in
                switch row {
                case .bankedReset(let credit):
                    historyItem("Banked expiry", date: credit.expiresAt, fallback: "No expiry reported")
                case .usageCredits(let date):
                    Button { isShowingCreditEditor = true } label: {
                        let balance = model.compactUsageCreditBalanceText.map { "\($0) credits" } ?? "Credits unavailable"
                        let stale = model.usageCreditReadingLabel == "Last known balance"
                        historyItem(stale ? "Last known · \(balance)" : balance, date: date, fallback: "Set expiration")
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Edit credit expiration date")
                    .help("\(model.usageCreditReadingLabel): \(model.usageCreditBalanceText)\nEdit credit expiration date")
                case .apiCredits(let date):
                    if let record = model.visibleAPICredit {
                        Button { APICreditPanel.shared.show(model: model) } label: {
                            historyItem("API credits", value: record.balanceText, date: date, fallback: "Set expiration")
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Update API credits")
                        .help("Last checked \(record.checkedAt.paceTimestamp(date: .abbreviated, time: .shortened))")
                    }
                }
            }
        }
    }

    private func historyItem(_ title: String, fields: DurationFields? = nil, value: String? = nil,
                             date: Date? = nil, fallback: String? = nil) -> some View {
        let duration = (fields ?? date.map { model.remainingTimeFields(until: $0) }).map {
            DurationDisplay(fields: $0, omitSecondsWithHours: true)
        }
        return VStack(alignment: .trailing, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 2 * displayScale) {
                // Prefer a complete single line, but keep long status labels readable.
                ViewThatFits(in: .horizontal) {
                    Text(title).fixedSize()
                    Text(title).font(.system(size: 9 * displayScale)).fixedSize()
                    Text(title).font(.system(size: 8 * displayScale)).fixedSize()
                    Text(title)
                }
                .foregroundStyle(PaceColors.secondary)
                Spacer(minLength: 0)
                if let value {
                    Text(value).fontWeight(.semibold)
                } else if let duration {
                    Text(duration.compactText).fontWeight(.semibold).lineLimit(1).layoutPriority(1)
                        .accessibilityLabel(duration.accessibilityLabel)
                }
            }
            if let detail = date?.paceTimestamp ?? fallback {
                Text(detail).font(.system(size: 9 * displayScale)).foregroundStyle(PaceColors.secondary)
            }
        }
        .monospacedDigit().lineLimit(2).minimumScaleFactor(0.85)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func details(_: PaceSnapshot) -> some View {
        if model.plannedIdleSeconds > 0 {
            PaceColumns { detailLabel("Planned idle") } middle: {
                durationValue(model.plannedIdleFields)
            } trailing: { EmptyView() }
            PaceColumns { detailLabel("Active time left") } middle: {
                durationValue(model.activeTimeRemainingFields)
            } trailing: { EmptyView() }
        }
        if runoutPrecedesStoppage(runout: model.projectedRunoutAt, stoppage: model.stoppageEndsAt) {
            runoutRow
            paceTimeRow
        } else {
            paceTimeRow
            runoutRow
        }
        ForEach(model.visibleResetCountdownTargets, id: \.date) { target in
            PaceColumns { detailLabel(resetLabel(for: target.kind)) } middle: {
                durationValue(model.remainingTimeFields(until: target.date))
            } trailing: { detailTimestamp(target.date) }
        }
    }

    private var showsStopUntil: Bool {
        model.visiblePaceTimeLabel == "Stoppage time" && model.plannedIdleSeconds == 0
    }

    @ViewBuilder private var paceTimeRow: some View {
        if (comparisonMode.showsProjectionRows || !showsStopUntil),
           let label = model.visiblePaceTimeLabel, let fields = model.paceTimeFields {
            PaceColumns {
                detailLabel(label == "Stoppage time"
                    ? (model.plannedIdleSeconds > 0 ? "Extra pause" : "Stop until") : label)
            } middle: { durationValue(fields) } trailing: { detailTimestamp(model.stoppageEndsAt) }
                .help(model.plannedIdleSeconds > 0
                    ? "Seven-day pace margin after excluding planned idle time"
                    : "Pace margin on the seven-day scale")
        }
    }

    @ViewBuilder private var runoutRow: some View {
        if comparisonMode.showsProjectionRows,
           let date = model.projectedRunoutAt, let fields = model.projectedRunoutCountdownFields {
            PaceColumns { detailLabel("Runout") } middle: {
                durationValue(fields)
            } trailing: { detailTimestamp(date) }
                .help(model.plannedIdleSeconds > 0
                    ? "Projected at the recent usage rate before the final planned idle period begins"
                    : "Projected at the recent usage rate")
        }
    }

    @ViewBuilder private var apiCredits: some View {
        if let record = model.visibleAPICredit {
            Button { APICreditPanel.shared.show(model: model) } label: {
                PaceColumns {
                    detailLabel("API credits")
                } middle: {
                    detailLabel(record.balanceText)
                } trailing: {
                    if let date = record.expiration?.midnight() {
                        detailTimestamp(date)
                    } else {
                        PaceInkText(value: "Set expiration")
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Update API credits, \(record.balanceText)")
            .help("Last checked \(record.checkedAt.paceTimestamp(date: .abbreviated, time: .shortened))")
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
                "Expires at the start of the selected date: \($0.paceTimestamp(date: .complete, time: .complete))"
            } ?? "Set the credit expiration date")
        }
    }

    private func bankedReset(_ credit: RateLimitResetCredit) -> some View {
        PaceColumns { detailLabel("Banked expiry") } middle: {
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
                Image(systemName: appUpdateStatusSymbol)
                    .foregroundStyle(model.appUpdateStatus.color)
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
            if #available(macOS 15, *) {
                BuildDetailsView(model: model).presentationSizing(.fitted)
            } else {
                BuildDetailsView(model: model)
            }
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

    private func percent(_ value: Double, places: Int) -> String {
        value.formatted(.number.precision(.fractionLength(places))) + "%"
    }

    private func resetLabel(for kind: ResetCountdownKind) -> String {
        switch kind {
        case .natural:
            "Reset"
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
        .help(value.map { $0.paceTimestamp(date: .complete, time: .complete) } ?? "")
    }

    private var displayScale: CGFloat {
        scaleOverride ?? (isLargeDisplay ? 2 : 1)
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

struct ResetOverrideEditor: View {
    @ObservedObject var model: PaceViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedDate: Date

    init(model: PaceViewModel) {
        self.model = model
        _selectedDate = State(initialValue: model.manualResetAt ?? model.now.addingTimeInterval(3_600))
    }

    // The picker edits whole minutes. A reset exactly at the weekly deadline
    // would have no effect, so the upper bound is strictly earlier.
    static func bounds(now: Date, reset: Date?) -> ClosedRange<Date>? {
        guard let reset else { return nil }
        let first = Date(timeIntervalSince1970: (floor(now.timeIntervalSince1970 / 60) + 1) * 60)
        let last = Date(timeIntervalSince1970: (ceil(reset.timeIntervalSince1970 / 60) - 1) * 60)
        return first <= last ? first...last : nil
    }

    private var bounds: ClosedRange<Date>? {
        Self.bounds(now: model.now, reset: model.snapshot?.weeklyWindow.resetsAt)
    }

    private func selection(in range: ClosedRange<Date>) -> Binding<Date> {
        Binding(get: {
            let minute = Date(timeIntervalSince1970: floor(selectedDate.timeIntervalSince1970 / 60) * 60)
            return min(max(minute, range.lowerBound), range.upperBound)
        }, set: { selectedDate = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Reset estimate")
                .font(Font.system(size: 15, weight: .medium))

            Text("Use this for a one-off reset expected before Codex's reported seven-day window ends.")
                .font(Font.system(size: 13))
                .foregroundStyle(PaceColors.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let bounds {
                DatePicker(
                    "Estimated reset by",
                    selection: selection(in: bounds),
                    in: bounds,
                    displayedComponents: [.date, .hourAndMinute]
                )
            } else {
                Text(model.snapshot == nil
                     ? "Waiting for Codex to report the weekly reset."
                     : "No full minute remains before the weekly reset.")
            }

            if let reportedResetAt = model.snapshot?.weeklyWindow.resetsAt {
                LabeledContent("Codex reports") {
                    Text(reportedResetAt.paceTimestamp(date: .abbreviated, time: .shortened))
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
                    guard let bounds else { return }
                    model.setManualResetAt(selection(in: bounds).wrappedValue)
                    dismiss()
                }
                .disabled(bounds == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .font(Font.system(size: 13))
        .padding(20)
        .frame(width: 390)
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
struct BoundedContentLayout: Layout {
    let maximumHeight: CGFloat
    let fillsHeight: Bool
    var respectsProposal = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let natural = subviews[0].sizeThatFits(.unspecified)
        let limit = respectsProposal ? min(proposal.height ?? maximumHeight, maximumHeight) : maximumHeight
        return CGSize(width: natural.width, height: fillsHeight ? limit : min(natural.height, limit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: .unspecified)
        subviews[1].place(at: bounds.origin, anchor: .topLeading,
                          proposal: ProposedViewSize(bounds.size))
    }
}

// History takes the space remaining after the toolbar, gauges and rows.
// Fixed-height charts distribute extra space across the gaps instead.
private struct DashboardWindowLayout: Layout {
    let scale: CGFloat
    private let chartIndex = 2
    let targetHeight: CGFloat?
    let fitsHistory: Bool
    let fitRows: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = measure(subviews, width: proposal.width)
        let gaps = spacing(after: sizes)
        return CGSize(width: sizes.map(\.width).max() ?? 0,
                      height: sizes.map(\.height).reduce(0, +) + gaps.reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = measure(subviews, width: bounds.width)
        let gaps = spacing(after: sizes)
        var y = bounds.minY
        for index in subviews.indices {
            let height = fitsHistory && index == chartIndex ? sizes[index].height : nil
            subviews[index].place(at: CGPoint(x: bounds.midX, y: y), anchor: .top,
                                  proposal: ProposedViewSize(width: bounds.width, height: height))
            y += sizes[index].height + gaps[index]
        }
    }

    private func measure(_ subviews: Subviews, width: CGFloat?) -> [CGSize] {
        var sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
        if fitsHistory, let targetHeight, sizes.indices.contains(chartIndex) {
            let fixedHeight = sizes.indices.filter { $0 != chartIndex }.reduce(CGFloat.zero) { $0 + sizes[$1].height }
            let available = targetHeight - fixedHeight - minimumSpacing(after: sizes).reduce(0, +)
            sizes[chartIndex] = subviews[chartIndex].sizeThatFits(
                ProposedViewSize(width: width, height: max(0, available)))
        }
        return sizes
    }

    private func minimumSpacing(after sizes: [CGSize]) -> [CGFloat] {
        let minimumGaps: [CGFloat] = sizes.indices.map { index in
            return switch index {
            case sizes.count - 1: 0
            case 0: (fitsHistory ? PaceMenuLayout.creditChartGap : PaceMenuLayout.groupGap) * scale
            case chartIndex... where fitsHistory: PaceMenuLayout.historyRowGap * scale
            case 1...chartIndex: PaceMenuLayout.creditChartGap * scale
            default: PaceMenuLayout.creditRowGap * scale
            }
        }
        return minimumGaps
    }

    private func spacing(after sizes: [CGSize]) -> [CGFloat] {
        let minimumGaps = minimumSpacing(after: sizes)
        if fitRows, let targetHeight, sizes.count > 1 {
            let available = targetHeight - sizes.map(\.height).reduce(0, +)
            let gap = max(PaceMenuLayout.pairGap * scale, available / CGFloat(sizes.count - 1))
            return sizes.indices.map { $0 == sizes.count - 1 ? 0 : gap }
        }
        guard sizes.count > 2 else { return minimumGaps }
        let additionalGap: CGFloat
        if let targetHeight {
            let minimumHeight = sizes.map(\.height).reduce(0, +) + minimumGaps.reduce(0, +)
            additionalGap = max(0, targetHeight - minimumHeight) / CGFloat(sizes.count - 2)
        } else {
            // Gives the four-row layout the reference window's aspect ratio at either preset.
            additionalGap = PaceMenuLayout.creditPreferredGapIncrease * scale
        }
        return minimumGaps.enumerated().map { index, gap in
            index > 0 && index < sizes.count - 1 ? gap + additionalGap : gap
        }
    }
}

struct DurationDisplay {
    let days: String?
    let hours: String?
    let minutes: String?
    let seconds: String?
    let accessibilityLabel: String

    var compactText: String {
        [days, hours, minutes, seconds].compactMap { $0 }.joined(separator: " ")
    }

    init(fields: DurationFields, omitSecondsWithHours: Bool = false) {
        days = fields.days > 0 ? "\(fields.days)d" : nil
        hours = fields.days > 0 || fields.hours > 0 ? "\(fields.hours)h" : nil
        minutes = fields.days > 0 || fields.hours > 0 || fields.minutes > 0
            ? "\(fields.minutes)m"
            : nil
        seconds = omitSecondsWithHours && hours != nil ? nil : "\(fields.seconds)s"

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
            seconds.map { _ in "\(fields.seconds) seconds" },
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
                .opacity(display.seconds == nil ? 0 : 1)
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

    var display: DurationDisplay { DurationDisplay(fields: fields, omitSecondsWithHours: true) }
    private func part(_ number: String, unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            // Reserve both digit positions without displaying a leading zero.
            PaceInkText(value: number, monospacedDigits: true).fixedSize()
                .frame(width: PaceMenuLayout.durationNumberWidth * scale, alignment: .trailing)
            PaceInkText(value: unit).frame(width: PaceMenuLayout.durationUnitWidth * scale, alignment: .leading)
        }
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
        usageUsedFraction = Self.clamp(window.usedPercent / 100)
        elapsedFraction = Self.clamp(
            1 - window.timeRemainingPercent(at: date) / 100
        )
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
    private static let dayCount = 7

    let progress: WeeklyTimelineProgress

    var body: some View {
        Group {
            GeometryReader { proxy in
                let usageWidth = proxy.size.width * progress.usageUsedFraction
                let markerX = proxy.size.width * progress.elapsedFraction

                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2 * scale)
                        .fill(.quaternary)
                    Rectangle()
                        .fill(PaceColors.usage)
                        .frame(width: usageWidth)
                    Canvas { context, size in
                        let dayWidth = size.width / Double(Self.dayCount)

                        for day in 1..<Self.dayCount {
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
