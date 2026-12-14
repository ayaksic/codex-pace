import CodexPaceCore
import Foundation

struct PaceHourlyRates {
    let recentPerHour: Double
    let remainingPerHour: Double

    private func percent(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.significantDigits(1...3))))%"
    }

    var recentPercent: String { percent(recentPerHour) }
    var remainingPercent: String { percent(remainingPerHour) }

    var recentLegendPercent: String {
        if recentPerHour > 0 && recentPerHour < 1 { return "<1%" }
        return "\(recentPerHour.formatted(.number.precision(.fractionLength(0))))%"
    }

    var summary: String {
        "Recent usage rate: \(recentPercent)/hour\nRemaining rate: \(remainingPercent)/hour"
    }
}

public struct DurationFields: Equatable, Sendable {
    public let days: Int
    public let hours: Int
    public let minutes: Int
    public let seconds: Int

    public init(days: Int = 0, hours: Int, minutes: Int, seconds: Int) {
        self.days = days
        self.hours = hours
        self.minutes = minutes
        self.seconds = seconds
    }
}

public enum ResetCountdownKind: Equatable, Sendable {
    case natural
    case manualEstimate
    case bankedResetExpiry
}

public enum AppUpdateStatus: Equatable, Sendable {
    case notChecked
    case checking
    case latest
    case notLatest(latestRevision: String)
    case developmentBuild
    case failed
}

public struct ResetCountdownTarget: Equatable, Sendable {
    public let date: Date
    public let kind: ResetCountdownKind

    public init(date: Date, kind: ResetCountdownKind) {
        self.date = date
        self.kind = kind
    }
}

enum ExpirationRow: Identifiable, Equatable {
    case apiCredits(Date?)
    case usageCredits(Date?)
    case bankedReset(RateLimitResetCredit)

    var id: String {
        switch self {
        case .apiCredits: "api-credits"
        case .usageCredits: "usage-credits"
        case .bankedReset(let credit): "banked-reset-\(credit.id)"
        }
    }

    var expiresAt: Date? {
        switch self {
        case .usageCredits(let date), .apiCredits(let date): date
        case .bankedReset(let credit): credit.expiresAt
        }
    }
}

@MainActor
public final class PaceViewModel: ObservableObject {
    @Published var syncStatus = "Local settings"
    @Published var canResumeOriginalAccount = false
    @Published var syncConflicts: [SettingConflict] = []
    private(set) var settingsSync: PaceSettingsSync?
    private var sharedReminderAt: Date?
    let opensAdaptiveHistory: Bool

    func launchComparison(timeline: Bool = false) -> PaceComparisonMode {
        if timeline { return .timeline }
        if opensAdaptiveHistory { return .history }
        return creditsPerSecond != nil ? .creditConsumption : .bars
    }

    @Published public var historyMode: HistoryPaceMode {
        didSet { defaults.set(historyMode.rawValue, forKey: "historyPaceMode") }
    }

    public var historyActiveHours: Bool {
        get { historyMode != .all }
        set { historyMode = newValue ? .active : .all }
    }

    var activeForecast: ActiveForecast? { historyForecast(using: nil) }

    func historyForecast(using comparison: HistoryComparison?) -> ActiveForecast? {
        guard historyActiveHours, let snapshot, let deadline = plannedStoppingTime else { return nil }
        let window = snapshot.weeklyWindow
        let profile = historyMode == .adaptive && comparison?.reset == window.resetsAt ? comparison?.profile : nil
        let hours = ActiveHours(start: min(window.startedAt, snapshot.fetchedAt), deadline: deadline, profile: profile)
        return ActiveForecast(hours: hours, snapshot: snapshot, now: now, fresh: hasCurrentUsageReading,
                              recent: hourlyRates?.recentPerHour,
                              allowsStop: resetCountdownTarget?.kind != .bankedResetExpiry,
                              recentStart: rateHistory?.observationStart,
                              basis: historyMode == .adaptive
                                  ? .adaptive(profile == nil ? nil : comparison?.historicalRate) : .recent)
    }

    private static let idlePlanKey = "plannedIdleTime"
    @Published private var idlePlan: IdlePlan?
    private struct UsageResetReading: Codable {
        let usedPercent: Double
        let fetchedAt: Date

        init(_ snapshot: PaceSnapshot) {
            usedPercent = snapshot.weeklyWindow.usedPercent
            fetchedAt = snapshot.fetchedAt
        }
    }

    private static let usageResetReadingKey = "usageResetReading"
    private static let creditConsumptionSnoozeUntilKey = "creditConsumptionSnoozeUntil"
    private static let updateCheckInterval: TimeInterval = 6 * 60 * 60
    // An old local reading cannot establish that a reset happened after a peer's edit.
    private static let importedResetEditKey = "importedManualResetEditTime"
    private static let manualResetAtKey = "manualResetAt"
    private static let lastWeeklyUsageRemainingPercentKey = "lastWeeklyUsageRemainingPercent"
    private static let recentCreditKey = "recentCodexCreditBalances"
    private static let recentUsageKey = "recentWeeklyUsage"

    private static let apiCreditKey = "manualAPICreditRecord"
    @Published private(set) var apiCredit: APICreditRecord?
    private let apiCreditReminder: @MainActor (PaceViewModel) -> Void

    public static let creditExpirationNoteKey = "usageCreditExpirationNote"
    @Published public private(set) var creditExpirationNote: CreditExpirationNote?

    @Published public private(set) var snapshot: PaceSnapshot?
    @Published public private(set) var now: Date
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var isRefreshing = false
    @Published public private(set) var manualResetAt: Date?
    @Published public private(set) var usageResetCount = 0
    @Published public private(set) var appUpdateStatus: AppUpdateStatus = .notChecked

    @Published public private(set) var isInstallingUpdate = false
    @Published public private(set) var installError: String?
    private let installUpdate: @MainActor (String, String) async throws -> Void

    public let appBuildInfo: AppBuildInfo

    var rollingWeekWindow: UsageWindow? {
        guard timer != nil, plannedIdleSeconds == 0,
              resetCountdownTarget == nil || resetCountdownTarget?.kind == .natural,
              let week = effectiveWeeklyWindow ?? snapshot?.weeklyWindow,
              week.resetsAt > now else { return nil }
        return week
    }

    var hasLiveClock: Bool { timer != nil }

    private var timer: Timer?
    private var lastAttempt: Date?
    private var lastWeeklyUsageRemainingPercent: Double?
    private var recentCreditConsumption: RecentCreditConsumption
    private var recentUsage: RecentUsage?
    private var lastUpdateCheckAttempt: Date?
    private let snapshotProvider: @Sendable () async throws -> PaceSnapshot
    private let defaults: UserDefaults
    private let latestRevisionProvider: @Sendable () async throws -> String
    private let creditConsumptionAlert: (@MainActor () -> Void)?
    private let usageResetAlert: @MainActor () -> Void
    private var lastUsageResetReading: (accountID: String?, reading: UsageResetReading)?
    private var lastCreditAlertWindowByAccount: [String: Date] = [:]
    private var bankedResetReminders: BankedResetReminderHistory
    private let bankedResetWarning: @MainActor ([BankedResetExpiryWarning], Bool) -> Void

    private let workloadStore: WorkloadStore?
    @Published private(set) var workload: WorkloadHistory?
    @Published private(set) var workloadFailed = false

    var pacingWorkload: WorkloadHistory? {
        workloadFailed ? nil : (combined?.workload ?? workload)
    }

    private(set) var combinedRevision = 0
    @Published private(set) var combined: CombinedHistory? {
        didSet { combinedRevision += 1 }
    }
    @Published private(set) var historyExchange = HistoryExchange(status: "Local only")
    private var historyGeneration = 0

    func refreshSharedHistory() {
        historyGeneration += 1
        let generation = historyGeneration
        guard let workload, let packet = workload.packet, let settingsSync, let account = snapshot?.accountID,
              packet.owner == HistoryPacket.identity(account) else {
            combined = nil
            return
        }
        let result = settingsSync.exchange(packet, encoded: workload.encodedPacket,
                                           partial: workload.partial, now: workload.asOf)
        historyExchange = result
        guard !result.peers.isEmpty else {
            combined = nil
            return
        }
        let packets = [packet] + result.peers
        Task { [weak self] in
            let value = await Task.detached(priority: .utility) {
                CombinedHistory(local: workload, packets: packets)
            }.value
            guard self?.historyGeneration == generation else { return }
            self?.combined = value
        }
    }

    // Use a peer's earlier account sample to fill a short local observation
    // window after wake. The endpoint always comes from this Mac's live poll.
    private var rateHistory: RecentUsage? {
        guard let current = snapshot, let polls = combined?.polls, !polls.isEmpty else { return recentUsage }
        return recentUsage?.including(polls, through: current)
    }

    private func recordWorkload(_ fresh: PaceSnapshot) {
        guard let workloadStore else { return }
        if snapshot?.accountID != fresh.accountID {
            workload = nil
            historyGeneration += 1
            combined = nil
            historyExchange = HistoryExchange(status: "Local only")
            workloadFailed = false
        }
        guard fresh.accountID?.isEmpty == false else { return }
        Task(priority: .utility) { [weak self] in
            do {
                let result = try await workloadStore.refresh(fresh)
                guard self?.snapshot?.accountID == fresh.accountID,
                      (self?.workload?.asOf ?? .distantPast) <= result.asOf else { return }
                guard self?.workload?.asOf != result.asOf || self?.workloadFailed == true else { return }
                self?.workload = result
                self?.refreshSharedHistory()
                self?.workloadFailed = false
            } catch {
                if self?.snapshot?.accountID == fresh.accountID { self?.workloadFailed = true }
            }
        }
    }

    public init(
        snapshot: PaceSnapshot? = nil,
        workloadStore: WorkloadStore? = nil,
        now: Date = Date(),
        pollingEnabled: Bool = true,
        enableCloudSync: Bool = false,
        opensAdaptiveHistory: Bool = false,
        defaults: UserDefaults = .standard,
        appBuildInfo: AppBuildInfo = AppBuildInfo(),
        snapshotProvider: @escaping @Sendable () async throws -> PaceSnapshot = {
            try await Task.detached(priority: .utility) { try CodexRateLimitClient().fetch() }.value
        },
        latestRevisionProvider: @escaping @Sendable () async throws -> String = {
            try await GitHubLatestRevisionClient.shared.latestRevision()
        },
        installUpdate: (@MainActor (String, String) async throws -> Void)? = nil,
        creditConsumptionAlert: (@MainActor () -> Void)? = nil,
        usageResetAlert: (@MainActor () -> Void)? = nil,
        apiCreditReminder: (@MainActor (PaceViewModel) -> Void)? = nil,
        bankedResetWarning: (@MainActor ([BankedResetExpiryWarning], Bool) -> Void)? = nil
    ) {
        self.apiCredit = defaults.data(forKey: Self.apiCreditKey)
            .flatMap { try? JSONDecoder().decode(APICreditRecord.self, from: $0) }
        self.apiCreditReminder = apiCreditReminder ?? { APICreditPanel.shared.show(model: $0, reminder: true) }
        self.snapshotProvider = snapshotProvider
        self.creditExpirationNote = defaults.string(forKey: Self.creditExpirationNoteKey).flatMap(CreditExpirationNote.init)
        self.workloadStore = workloadStore
        self.snapshot = snapshot
        self.now = now
        self.defaults = defaults
        self.opensAdaptiveHistory = opensAdaptiveHistory
        let savedMode = defaults.string(forKey: "historyPaceMode").flatMap(HistoryPaceMode.init(rawValue:))
            ?? (defaults.bool(forKey: "historyActiveHours") ? .active : .all)
        // Migrate All hours once, then respect subsequent explicit choices.
        if opensAdaptiveHistory && !defaults.bool(forKey: "adaptiveHistoryDefaultApplied") {
            let migrated: HistoryPaceMode = savedMode == .all ? .adaptive : savedMode
            self.historyMode = migrated
            defaults.set(migrated.rawValue, forKey: "historyPaceMode")
            defaults.set(true, forKey: "adaptiveHistoryDefaultApplied")
        } else {
            self.historyMode = savedMode
        }
        self.idlePlan = defaults.data(forKey: Self.idlePlanKey)
            .flatMap { try? JSONDecoder().decode(IdlePlan.self, from: $0) }
        self.appBuildInfo = appBuildInfo
        self.installUpdate = installUpdate ?? SourceAppUpdater.run
        self.latestRevisionProvider = latestRevisionProvider
        self.creditConsumptionAlert = creditConsumptionAlert
        self.usageResetAlert = usageResetAlert ?? {
            UsageResetAlertPresenter.shared.show()
        }
        self.bankedResetReminders = BankedResetReminderHistory(defaults: defaults)
        self.bankedResetWarning = bankedResetWarning ?? { warnings, shouldPresent in
            BankedResetExpiryAlertPresenter.shared.update(warnings, shouldPresent: shouldPresent)
        }
        self.lastUsageResetReading = snapshot.map { ($0.accountID, UsageResetReading($0)) }
        self.lastWeeklyUsageRemainingPercent = defaults.object(
            forKey: Self.lastWeeklyUsageRemainingPercentKey
        ) as? Double
        recentCreditConsumption = defaults.data(forKey: Self.recentCreditKey)
            .flatMap { try? JSONDecoder().decode(RecentCreditConsumption.self, from: $0) } ?? RecentCreditConsumption()
        if let snapshot { recentCreditConsumption.record(snapshot) }
        self.recentUsage = defaults.data(forKey: Self.recentUsageKey)
            .flatMap { try? JSONDecoder().decode(RecentUsage.self, from: $0) }
        if let snapshot {
            if recentUsage == nil {
                recentUsage = RecentUsage(snapshot)
            } else {
                recentUsage?.record(snapshot)
            }
        }

        if let storedDate = defaults.object(forKey: Self.manualResetAtKey) as? Date,
           storedDate > now {
            manualResetAt = storedDate
        } else {
            manualResetAt = nil
            defaults.removeObject(forKey: Self.manualResetAtKey)
        }

        self.sharedReminderAt = apiCredit?.lastReminderAt
        if enableCloudSync {
            settingsSync = PaceSettingsSync.live(model: self, defaults: defaults)
            settingsSync?.refresh()
        }
        if snapshot != nil {
            clearInvalidIdlePlan()
            updatePaceGuidance()
        }
        guard pollingEnabled else { return }
        Task { await refresh() }
        Task { await checkForUpdates() }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.updateClock(at: Date())
                if self.isAutoRefreshDue(at: self.now) {
                    await self.refresh()
                }
                self.checkBankedResetReminders()
                if self.lastUpdateCheckAttempt.map({
                    self.now.timeIntervalSince($0) >= Self.updateCheckInterval
                }) ?? true {
                    await self.checkForUpdates()
                }
            }
        }
    }

    func updateClock(at date: Date) {
        let previousDeadline = plannedStoppingTime
        now = date
        checkAPICreditReminder(at: now)
        clearExpiredManualResetIfNeeded()
        clearInvalidIdlePlan()
        if plannedStoppingTime != previousDeadline { updatePaceGuidance() }
    }

    public func saveAPICredit(balance: Decimal, expiration: CreditExpirationNote?, confirmBalance: Bool) {
        guard balance >= 0 else { return }
        let refreshed = confirmBalance || balance != apiCredit?.balance
        let record = APICreditRecord(balance: balance, expirationDay: expiration?.isoDate,
                                     checkedAt: refreshed ? now : apiCredit?.checkedAt ?? now,
                                     lastReminderAt: apiCredit?.lastReminderAt)
        storeAPICredit(record)
        settingsSync?.record(.credit(record.withoutReminder), for: .apiCredit, at: now)
    }

    func checkAPICreditReminder(at date: Date) {
        guard !syncConflicts.contains(where: { $0.key == .apiCredit }), var record = apiCredit, record.reminderDue(at: date) else { return }
        record.lastReminderAt = date
        sharedReminderAt = date
        storeAPICredit(record)
        settingsSync?.record(.reminder(date), for: .reminder, at: date)
        if apiCredit?.lastReminderAt == date, apiCredit?.needsCheck(at: date) == true { apiCreditReminder(self) }
    }

    private func storeAPICredit(_ record: APICreditRecord) {
        guard let data = try? JSONEncoder().encode(record) else { return }
        defaults.set(data, forKey: Self.apiCreditKey)
        apiCredit = record
    }

    var creditsPerSecond: Double? {
        guard hasCurrentUsageReading, let snapshot, snapshot.weeklyWindow.resetsAt > now,
              recentCreditConsumption.includes(snapshot) else { return nil }
        return recentCreditConsumption.creditsPerSecond
    }

    var currentCreditGauges: CreditGaugeReading? {
        guard creditsPerSecond != nil else { return nil }
        return recentCreditConsumption.currentGauges
    }

    var creditGaugeHistory: [CreditGaugeReading] {
        guard let snapshot, recentCreditConsumption.matchesContext(snapshot) else { return [] }
        return recentCreditConsumption.gaugeHistory
    }
    var previousCreditGauges: CreditGaugeReading? { recentCreditConsumption.previousGauges }
    var creditConsumptionHistory: CreditConsumptionHistory {
        guard let snapshot, recentCreditConsumption.matchesAccount(snapshot) else { return CreditConsumptionHistory() }
        return recentCreditConsumption.consumptionHistory(asOf: snapshot.fetchedAt)
    }

    var creditRateBasis: String {
        let span = durationFields(totalSeconds: Int(recentCreditConsumption.measuredSpan))
        return "Average over \(DurationDisplay(fields: span).compactText) from \(recentCreditConsumption.readingCount) balance readings"
    }

    var creditRunwayIsEarly: Bool { recentCreditConsumption.observedDropCount == 1 }

    var creditRunwayFields: DurationFields? {
        creditsPerSecond.flatMap(creditRunwayFields(atRate:))
    }

    var lastMinuteCreditRunwayFields: DurationFields? {
        guard let minute = currentCreditGauges?.minute else { return nil }
        return creditRunwayFields(atRate: NSDecimalNumber(decimal: minute).doubleValue / 60)
    }

    func lastCollectionCreditRunwayFields(spent: Decimal) -> DurationFields? {
        creditRunwayFields(atRate: NSDecimalNumber(decimal: spent).doubleValue / CreditConsumptionHistory.period)
    }

    private func creditRunwayFields(atRate rate: Double) -> DurationFields? {
        guard rate.isFinite, rate > 0,
              let seconds = recentCreditConsumption.remainingSeconds(rate: rate, at: now) else { return nil }
        return durationFields(totalSeconds: seconds)
    }

    public var usageCreditBalanceText: String {
        UsageCreditBalance.formatted(snapshot?.creditBalance) ?? "Unavailable"
    }

    public var compactUsageCreditBalanceText: String? {
        UsageCreditBalance.compactFormatted(snapshot?.creditBalance)
    }

    public var creditExpirationAt: Date? { creditExpirationNote?.midnight() }

    public var usageCreditReadingLabel: String {
        errorMessage != nil && UsageCreditBalance.formatted(snapshot?.creditBalance) != nil
            ? "Last known balance" : "Balance"
    }

    public var creditExpirationDayText: String? {
        guard let note = creditExpirationNote else { return nil }
        let days = note.daysRemaining(at: now)
        if days < 0 { return "Expiration date passed" }
        if days == 0 { return "0 days" }
        return "\(days) day\(days == 1 ? "" : "s")"
    }

    public func setCreditExpirationNote(_ note: CreditExpirationNote) {
        creditExpirationNote = note
        defaults.set(note.isoDate, forKey: Self.creditExpirationNoteKey)
        settingsSync?.record(.expiration(note.isoDate), for: .creditExpiration, at: now)
    }

    public func removeCreditExpirationNote() {
        creditExpirationNote = nil
        defaults.removeObject(forKey: Self.creditExpirationNoteKey)
        settingsSync?.record(.cleared, for: .creditExpiration, at: now)
    }

    public var appUpdateStatusText: String {
        switch appUpdateStatus {
        case .notChecked:
            "Check latest"
        case .checking:
            "Checking…"
        case .latest:
            "Latest"
        case .notLatest:
            "Not latest"
        case .developmentBuild:
            "Development build"
        case .failed:
            "Check failed"
        }
    }

    public func updateAndRelaunch() async {
        guard !isInstallingUpdate, case let .notLatest(revision) = appUpdateStatus else { return }
        isInstallingUpdate = true
        installError = nil
        defer { isInstallingUpdate = false }
        do {
            try await installUpdate(appBuildInfo.sourceRevision, revision)
        } catch {
            installError = error.localizedDescription
        }
    }

    public func checkForUpdates() async {
        guard !isInstallingUpdate, appUpdateStatus != .checking else { return }
        guard appBuildInfo.canCheckLatestRevision else {
            appUpdateStatus = .developmentBuild
            return
        }

        lastUpdateCheckAttempt = Date()
        appUpdateStatus = .checking
        do {
            let latestRevision = try await latestRevisionProvider()
            if latestRevision == appBuildInfo.sourceRevision {
                installError = nil
                appUpdateStatus = .latest
            } else {
                appUpdateStatus = .notLatest(latestRevision: latestRevision)
            }
        } catch {
            appUpdateStatus = .failed
        }
    }

    public var menuBarText: String { menuBarLabel.text }

    public var menuBarLabel: (text: String, accessibilityLabel: String) {
        if creditsPerSecond != nil, let balance = compactUsageCreditBalanceText {
            return (balance, "\(balance) Codex credits remaining")
        }
        guard let weeklyWindow = effectiveWeeklyWindow else { return ("— / —", "Usage and time remaining unavailable") }
        let usage = weeklyWindow.usageRemainingPercent.formatted(
            .number
                .precision(.fractionLength(0))
                .locale(Locale(identifier: "en_US_POSIX"))
        )
        let text = "\(usage)% / \(timeRemainingPercentageText)"
        return (text, "Usage left, then time remaining: \(text)")
    }

    public var timeRemainingPercentageText: String {
        effectiveWeeklyWindow?.timeRemainingPercentageText(at: now) ?? "—"
    }

    func allowanceTimeRemainingPercentageText(for weeklyWindow: UsageWindow) -> String {
        if plannedIdleSeconds == 0,
           resetCountdownTarget == nil || resetCountdownTarget?.kind == .natural {
            return preciseTimeRemainingPercentageText(weeklyWindow)
        }
        return weeklyWindow.timeRemainingPercentageText(at: now)
    }

    var creditCardTimeRemainingPercentageText: String {
        guard plannedIdleSeconds == 0, resetCountdownTarget?.kind == .natural,
              let weeklyWindow = effectiveWeeklyWindow else { return timeRemainingPercentageText }
        return preciseTimeRemainingPercentageText(weeklyWindow)
    }

    private func preciseTimeRemainingPercentageText(_ weeklyWindow: UsageWindow) -> String {
        weeklyWindow.timeRemainingPercent(at: now).formatted(
            .number.precision(.fractionLength(4)).locale(Locale(identifier: "en_US_POSIX"))
        ) + "%"
    }

    public var paceText: String {
        if paceGuidance == .onPace { return paceMetricLabel }
        guard let paceMetricValue else { return paceMetricLabel }
        return "\(paceMetricLabel) (\(paceMetricValue))"
    }

    public var paceMetricLabel: String {
        if snapshot?.weeklyWindow.usageRemainingPercent == 0 { return "Stopped" }
        if plannedIdleSeconds > 0 && activeTimeRemainingSeconds == 0 { return "No active time" }
        if let paceGuidance { return paceGuidance.rawValue }
        guard let position = weeklyPositionPoints else { return "Unavailable" }
        if position < 0 { return "Below pace" }
        if position > 0 { return "Above pace" }
        return "Even pace"
    }

    private static func signedPaceGap(_ position: Double) -> String {
        let rounded = (position * 10).rounded() / 10
        guard rounded != 0 else { return "0%" }
        return rounded.formatted(.percent.scale(1).precision(.fractionLength(0...1)).sign(strategy: .always()))
    }

    public var paceMetricValue: String? {
        guard let guidance = displayedGuidance else {
            return weeklyPositionPoints.map(Self.signedPaceGap)
        }
        switch guidance.state {
        case .slowDown:
            let reduction = (1 - 1 / guidance.rateRatio) * 100
            return "\(Int(reduction.rounded(.up)))%"
        case .onPace: return "0%"
        case .catchingUp, .speedUp:
            return Self.signedPaceGap(guidance.position)
        }
    }

    // Use the History line while the recent hourly rate is still warming up.
    var weeklyPositionPoints: Double? {
        guard hasCurrentUsageReading, activeTimeRemainingSeconds > 0,
              let window = snapshot?.weeklyWindow, window.usageRemainingPercent > 0,
              let deadline = plannedStoppingTime else { return nil }
        let position = window.usageRemainingPercent - window.evenPacePercent(at: now, stoppingAt: deadline)
        return (position * 10).rounded() / 10
    }

    private var displayedGuidance: PaceGuidanceHistory? {
        guard paceEstimate != nil else { return nil }
        return recentUsage?.guidance
    }

    var paceGuidance: PaceGuidance? { displayedGuidance?.state }

    var paceBadgeHelp: String {
        let meaning: String
        switch paceGuidance {
        case .catchingUp: meaning = "Percentage points below even pace"
        case .speedUp: meaning = "Percentage points above even pace"
        case .slowDown: meaning = "Reduction in hourly usage needed"
        case .onPace: meaning = "No reduction needed"
        default: return paceMetricHelp
        }
        let hold = displayedGuidance?.isConfirmingChange == true ? "\nConfirming a rate change (10 min)" : ""
        return meaning + hold + "\n" + paceMetricHelp
    }

    var recentAllowanceReadings: [WeeklyUsageReading] { recentUsage?.weeklyReadings ?? [] }

    var hourlyRates: PaceHourlyRates? {
        guard let estimate = paceEstimate else { return nil }
        return PaceHourlyRates(recentPerHour: estimate.percentUsedPerSecond * 3_600,
                               remainingPerHour: estimate.affordableRate * 3_600)
    }

    var paceMetricHelp: String {
        if let hourlyRates { return hourlyRates.summary }
        if snapshot?.weeklyWindow.usageRemainingPercent == 0 { return "Weekly usage left: 0%" }
        if plannedIdleSeconds > 0 && activeTimeRemainingSeconds == 0 { return "Active time left: 0h" }
        guard hasCurrentUsageReading, activeTimeRemainingSeconds > 0 else { return "Rate unavailable" }
        return "Gap from the History chart’s even-pace line, in percentage points. Rate guidance starts after 15 minutes of readings."
    }

    public var zeroUsageCatchUpText: String? {
        guard
            let interval = effectiveWeeklyWindow?.zeroUsageCatchUpTimeInterval(at: now)
        else {
            return nil
        }

        return formatDuration(interval)
    }

    public var paceTimeLabel: String? {
        if plannedIdleSeconds > 0 && activeTimeRemainingSeconds == 0 { return nil }
        guard let state = currentPaceState else { return nil }
        switch state {
        case .ahead:
            return "Time ahead"
        case .onPace:
            return nil
        case .behind:
            return resetCountdownTarget?.kind == .bankedResetExpiry ? nil : "Stoppage time"
        }
    }

    var visiblePaceTimeLabel: String? {
        // A seven-day pace margin can suggest the opposite action from the recent rate.
        switch (paceMetricState, currentPaceState) {
        case (.onPace, .behind), (.behind, .ahead): return nil
        default: break
        }
        let resetTargets = visibleResetCountdownTargets
        if currentPaceState == .ahead,
           resetTargets.contains(where: { $0.kind == .manualEstimate }) {
            return nil
        }
        if let stoppageEndsAt,
           resetTargets.contains(where: { $0.kind == .natural && $0.date == stoppageEndsAt }) {
            return nil
        }
        return paceTimeLabel
    }

    public var paceTimeFields: DurationFields? {
        guard let weeklyWindow = effectiveWeeklyWindow,
              paceTimeLabel != nil else { return nil }
        return durationFields(
            totalSeconds: max(
                0,
                Int(abs(weeklyWindow.paceTimeDeltaInterval(at: now)).rounded(.down))
            )
        )
    }

    public var stoppageEndsAt: Date? {
        guard let weeklyWindow = effectiveWeeklyWindow,
              currentPaceState == .behind,
              resetCountdownTarget?.kind != .bankedResetExpiry else { return nil }
        return now.addingTimeInterval(
            -weeklyWindow.paceTimeDeltaInterval(at: now)
        )
    }

    public var projectedRunoutAt: Date? {
        guard let snapshot, let estimate = paceEstimate,
              estimate.runoutInterval < estimate.activeSeconds else { return nil }
        return snapshot.fetchedAt.addingTimeInterval(estimate.runoutInterval)
    }

    public var projectedRunoutCountdownFields: DurationFields? {
        guard let projectedRunoutAt else { return nil }
        return remainingTimeFields(until: projectedRunoutAt)
    }

    public var effectiveWeeklyWindow: UsageWindow? {
        guard let weeklyWindow = snapshot?.weeklyWindow,
              let target = resetCountdownTarget else { return nil }
        return UsageWindow(
            usedPercent: weeklyWindow.usedPercent,
            durationMinutes: weeklyWindow.durationMinutes,
            resetsAt: target.date.addingTimeInterval(-plannedIdleSeconds)
        )
    }

    public var timeRemainingLabel: String {
        if plannedIdleSeconds > 0 { return "Active time left" }
        return switch resetCountdownTarget?.kind {
        case .bankedResetExpiry: "To expiration"
        case .manualEstimate: "Early reset"
        default: "Week left"
        }
    }

    public var timelineLabel: String {
        switch resetCountdownTarget?.kind {
        case .bankedResetExpiry: "Expiry"
        case .manualEstimate: "Est."
        default: "Week"
        }
    }

    public var timelineDescription: String {
        if plannedIdleSeconds > 0 {
            return "Seven-day scale with planned idle time excluded; reset date is unchanged"
        }
        return switch resetCountdownTarget?.kind {
        case .bankedResetExpiry: "Seven-day scale ending at banked reset expiration"
        case .manualEstimate: "Seven-day scale ending at estimated reset"
        default: "Seven-day usage timeline"
        }
    }

    public var currentPaceDelta: Double? {
        guard let weeklyWindow = effectiveWeeklyWindow else { return nil }
        return weeklyWindow.usageRemainingPercent - weeklyWindow.timeRemainingPercent(at: now)
    }

    /// Instantaneous rate state for timing projections. The badge uses confirmed guidance.
    public var paceMetricState: PaceState? {
        guard let estimate = paceEstimate else { return nil }
        return estimate.rateRatio > 1 ? .behind : .onPace
    }

    var hasCurrentUsageReading: Bool {
        guard let snapshot, errorMessage == nil else { return false }
        return (0...(2 * autoRefreshInterval)).contains(now.timeIntervalSince(snapshot.fetchedAt))
    }

    private struct PaceEstimate {
        let remainingPercent: Double
        let percentUsedPerSecond: Double
        let activeSeconds: TimeInterval

        var runoutInterval: TimeInterval {
            percentUsedPerSecond == 0 ? .infinity : remainingPercent / percentUsedPerSecond
        }
        var affordableRate: Double { remainingPercent / activeSeconds }
        var rateRatio: Double { percentUsedPerSecond / affordableRate }
    }

    private var paceEstimate: PaceEstimate? {
        guard hasCurrentUsageReading, activeTimeRemainingSeconds > 0, let snapshot,
              snapshot.weeklyWindow.usageRemainingPercent > 0, let rate = rateHistory?.percentUsedPerSecond,
              let stoppingTime = plannedStoppingTime else { return nil }
        // Anchor both the rate and remaining time to the latest reading.
        return PaceEstimate(remainingPercent: snapshot.weeklyWindow.usageRemainingPercent,
                            percentUsedPerSecond: rate, activeSeconds: stoppingTime.timeIntervalSince(snapshot.fetchedAt))
    }

    public var currentPaceState: PaceState? {
        guard let delta = currentPaceDelta else { return nil }
        if delta == 0 { return .onPace }
        return delta > 0 ? .ahead : .behind
    }

    public func remainingTimeFields(until date: Date) -> DurationFields {
        durationFields(
            totalSeconds: max(0, Int(date.timeIntervalSince(now).rounded(.down)))
        )
    }

    public var nextRefreshAt: Date? {
        (lastAttempt ?? snapshot?.fetchedAt)?.addingTimeInterval(autoRefreshInterval)
    }

    public var autoRefreshInterval: TimeInterval {
        guard let remaining = snapshot?.weeklyWindow.usageRemainingPercent else { return 60 }
        // Match the whole-percent menu display, including fractional protocol readings.
        return remaining.rounded(.toNearestOrEven) < 2 ? CreditConsumptionHistory.period : 60
    }

    func isAutoRefreshDue(at date: Date) -> Bool {
        nextRefreshAt.map { date >= $0 } ?? true
    }

    public var nextRefreshCountdownFields: DurationFields? {
        guard let nextRefreshAt else { return nil }
        let totalSeconds = max(
            0,
            Int(nextRefreshAt.timeIntervalSince(now).rounded(.up))
        )
        return durationFields(totalSeconds: totalSeconds)
    }

    /// A banked reset's expiration can be a pacing deadline, but it does not reset the allowance.
    var weeklyResetTarget: ResetCountdownTarget? {
        guard let natural = snapshot?.weeklyWindow.resetsAt else { return nil }
        if let manualResetAt, manualResetAt > now, manualResetAt < natural {
            return ResetCountdownTarget(date: manualResetAt, kind: .manualEstimate)
        }
        return ResetCountdownTarget(date: natural, kind: .natural)
    }

    public var resetCountdownTarget: ResetCountdownTarget? {
        guard var target = weeklyResetTarget else { return nil }
        let earliestBankedResetExpiry = availableBankedResetCredits
            .filter {
                $0.resetType.caseInsensitiveCompare("codexRateLimits") == .orderedSame
            }
            .compactMap(\.expiresAt)
            .min()
        if let earliestExpiry = earliestBankedResetExpiry, earliestExpiry < target.date {
            target = ResetCountdownTarget(date: earliestExpiry, kind: .bankedResetExpiry)
        }

        return target
    }

    /// Only the pacing target is shown. An active manual estimate also hides
    /// the reported weekly reset when that reset is still the target.
    var visibleResetCountdownTargets: [ResetCountdownTarget] {
        guard let target = resetCountdownTarget else { return [] }
        return target.kind == .natural && isManualResetActive ? [] : [target]
    }

    public var displayedResetAt: Date? {
        resetCountdownTarget?.date
    }

    public var isManualResetActive: Bool {
        manualResetAt.map { $0 > now } ?? false
    }

    public var availableBankedResetCount: Int {
        max(0, snapshot?.rateLimitResetCredits?.availableCount ?? 0)
    }

    public var availableBankedResetCredits: [RateLimitResetCredit] {
        (snapshot?.rateLimitResetCredits?.credits ?? [])
            .filter { credit in
                credit.status.caseInsensitiveCompare("available") == .orderedSame
                    && (credit.expiresAt.map { $0 > now } ?? true)
            }
            .sorted { left, right in
                switch (left.expiresAt, right.expiresAt) {
                case let (leftDate?, rightDate?):
                    leftDate < rightDate
                case (_?, nil):
                    true
                case (nil, _?):
                    false
                case (nil, nil):
                    left.grantedAt < right.grantedAt
                }
            }
    }

    public var bankedResetCountWithoutDetails: Int {
        max(0, availableBankedResetCount - availableBankedResetCredits.count)
    }

    var visibleBankedResetCredits: [RateLimitResetCredit] {
        guard let expiry = visibleResetCountdownTargets.first(where: { $0.kind == .bankedResetExpiry })?.date
        else { return availableBankedResetCredits }
        return availableBankedResetCredits.filter { $0.expiresAt != expiry }
    }

    var visibleAPICredit: APICreditRecord? {
        guard let apiCredit, apiCredit.balance > 0 else { return nil }
        return apiCredit
    }

    /// Dated rows come first, earliest expiration first. Preserve the existing
    /// order for ties and undated rows.
    var visibleExpirationRows: [ExpirationRow] {
        let bankedCredits = availableBankedResetCount > 0 ? visibleBankedResetCredits : []
        let rows = [ExpirationRow.usageCredits(creditExpirationAt)]
            + bankedCredits.map(ExpirationRow.bankedReset)
            + (visibleAPICredit.map { [ExpirationRow.apiCredits($0.expiration?.midnight())] } ?? [])
        return rows.sorted { ($0.expiresAt ?? .distantFuture) < ($1.expiresAt ?? .distantFuture) }
    }

    public func setManualResetAt(_ date: Date) {
        guard date > now else { return }
        manualResetAt = date
        defaults.removeObject(forKey: Self.importedResetEditKey)
        defaults.set(date, forKey: Self.manualResetAtKey)
        settingsSync?.record(.reset(date), for: .manualReset, at: now)
        clearInvalidIdlePlan()
        updatePaceGuidance()
        if let usageRemainingPercent = snapshot?.weeklyWindow.usageRemainingPercent {
            rememberWeeklyUsageRemainingPercent(usageRemainingPercent)
        }
    }

    public func clearManualReset() {
        guard manualResetAt != nil else { return }
        manualResetAt = nil
        defaults.removeObject(forKey: Self.importedResetEditKey)
        defaults.removeObject(forKey: Self.manualResetAtKey)
        settingsSync?.record(.cleared, for: .manualReset, at: now)
        clearInvalidIdlePlan()
        updatePaceGuidance()
    }

    /// A manual budget of idle time still ahead, scoped to this account and usage window.
    /// It does not infer sleep or subtract breaks that have already happened.
    private var scheduledIdleSeconds: TimeInterval {
        guard let plan = idlePlan, snapshot != nil, !isIdlePlanInvalid else { return 0 }
        return plan.seconds
    }

    public var plannedIdleSeconds: TimeInterval {
        min(scheduledIdleSeconds, remainingTargetSeconds)
    }

    // History keeps the original cutoff visible even after the idle period begins.
    var plannedStoppingTime: Date? {
        resetCountdownTarget?.date.addingTimeInterval(-scheduledIdleSeconds)
    }

    private var isIdlePlanInvalid: Bool {
        guard let plan = idlePlan, let snapshot else { return false }
        guard plan.seconds.isFinite, plan.seconds > 0 else { return true }
        // Missing identity is not an account switch. Refreshed deadlines and
        // pacing targets are not reset events either; never use exact date equality.
        if let savedAccount = plan.accountID, !savedAccount.isEmpty,
           let currentAccount = snapshot.accountID, !currentAccount.isEmpty,
           savedAccount != currentAccount { return true }
        let window = snapshot.weeklyWindow
        if let created = plan.createdAt, snapshot.fetchedAt < created { return false }
        if plan.usedPercent > 0 && window.usedPercent == 0 { return true }
        // Recognize a completed weekly rollover even if usage has already resumed
        // before the first reading. A small correction to the deadline cannot do this.
        let windowStartedAt = window.resetsAt.addingTimeInterval(-Double(window.durationMinutes) * 60)
        return now >= plan.resetAt && windowStartedAt >= plan.resetAt
    }

    public var remainingTargetSeconds: TimeInterval {
        max(0, resetCountdownTarget?.date.timeIntervalSince(now) ?? 0)
    }

    public var activeTimeRemainingSeconds: TimeInterval {
        max(0, remainingTargetSeconds - plannedIdleSeconds)
    }

    public var plannedIdleFields: DurationFields {
        durationFields(totalSeconds: Int(plannedIdleSeconds.rounded(.down)))
    }

    public var activeTimeRemainingFields: DurationFields {
        durationFields(totalSeconds: Int(activeTimeRemainingSeconds.rounded(.down)))
    }

    public func setPlannedIdleHours(_ hours: Double) {
        guard hours.isFinite, hours >= 0, hours <= remainingTargetSeconds / 3_600,
              let snapshot, resetCountdownTarget != nil else { return }
        guard hours > 0 else { clearPlannedIdleTime(); return }
        let plan = IdlePlan(seconds: hours * 3_600,
                            resetAt: snapshot.weeklyWindow.resetsAt,
                            accountID: snapshot.accountID, usedPercent: snapshot.weeklyWindow.usedPercent, createdAt: now)
        idlePlan = plan
        updatePaceGuidance()
        if let data = try? JSONEncoder().encode(plan) {
            defaults.set(data, forKey: Self.idlePlanKey)
            settingsSync?.record(.idle(plan), for: .idlePlan, at: now)
        }
    }

    public func clearPlannedIdleTime() {
        guard idlePlan != nil else { return }
        idlePlan = nil
        updatePaceGuidance()
        defaults.removeObject(forKey: Self.idlePlanKey)
        settingsSync?.record(.cleared, for: .idlePlan, at: now)
    }

    private func clearInvalidIdlePlan() {
        // A relaunch may take several timer ticks to fetch its first reading.
        guard snapshot != nil else { return }
        if let planAccount = idlePlan?.accountID, let account = snapshot?.accountID,
           !planAccount.isEmpty, !account.isEmpty, planAccount != account, settingsSync != nil {
            // Another account on this Mac cannot retire the shared account’s idle plan.
            return
        }
        if isIdlePlanInvalid { clearPlannedIdleTime() }
    }

    private func formatDuration(_ interval: TimeInterval) -> String {
        let totalMinutes = max(1, Int((interval / 60).rounded()))
        let days = totalMinutes / (24 * 60)
        let hours = totalMinutes % (24 * 60) / 60
        let minutes = totalMinutes % 60

        return [
            days == 0 ? nil : "\(days)d",
            hours == 0 ? nil : "\(hours)h",
            minutes == 0 ? nil : "\(minutes)m",
        ]
        .compactMap { $0 }
        .joined(separator: " ")
    }

    private func durationFields(totalSeconds: Int) -> DurationFields {
        DurationFields(
            days: totalSeconds / 86_400,
            hours: totalSeconds % 86_400 / 3_600,
            minutes: totalSeconds % 3_600 / 60,
            seconds: totalSeconds % 60
        )
    }

    private func clearExpiredManualResetIfNeeded() {
        guard let manualResetAt, manualResetAt <= now else { return }
        clearManualReset()
    }

    package func applyFreshSnapshot(_ freshSnapshot: PaceSnapshot, now: Date = Date()) {
        if let snapshot, snapshot.accountID == freshSnapshot.accountID,
           freshSnapshot.fetchedAt < snapshot.fetchedAt { return }
        errorMessage = nil
        let usageRemainingPercent = freshSnapshot.weeklyWindow.usageRemainingPercent
        let importedEdit = defaults.object(forKey: Self.importedResetEditKey) as? Date
        let resetAfterEstimate = importedEdit.map { freshSnapshot.weeklyWindow.startedAt >= $0 } ?? true
        if isManualResetActive, resetAfterEstimate,
           let lastWeeklyUsageRemainingPercent,
           lastWeeklyUsageRemainingPercent < 100,
           usageRemainingPercent == 100 {
            clearManualReset()
        }

        if let importedEdit, freshSnapshot.fetchedAt >= importedEdit {
            defaults.removeObject(forKey: Self.importedResetEditKey)
        }
        let creditInterval = CreditBalanceInterval(previous: snapshot, current: freshSnapshot)
        let alertInterval = recentCreditConsumption.alertInterval(creditInterval, for: freshSnapshot)
        recentCreditConsumption.record(freshSnapshot, interval: creditInterval)
        if recentCreditConsumption.hasReadings, let data = try? JSONEncoder().encode(recentCreditConsumption) {
            defaults.set(data, forKey: Self.recentCreditKey)
        }
        let shouldAlert = shouldAlertForCreditConsumption(freshSnapshot, interval: alertInterval, now: now)
        let didResetUsage = shouldAlertForUsageReset(freshSnapshot)
        if didResetUsage || ((snapshot?.weeklyWindow.usedPercent ?? 0) > 0 && freshSnapshot.weeklyWindow.usedPercent == 0) {
            let matchingAccount = settingsSync == nil || idlePlan?.accountID == nil || idlePlan?.accountID == freshSnapshot.accountID
            if let plan = idlePlan, matchingAccount, (plan.createdAt ?? .distantPast) <= freshSnapshot.fetchedAt {
                // A plan entered on the peer at 100% already belongs to the new week.
                let alreadyReflectsReset = plan.usedPercent == 0
                    && (snapshot?.fetchedAt ?? .distantPast) < (plan.createdAt ?? .distantPast)
                    && freshSnapshot.weeklyWindow.startedAt < plan.resetAt
                if !alreadyReflectsReset { clearPlannedIdleTime() }
            }
            usageResetCount += 1
        }
        rememberWeeklyUsageRemainingPercent(usageRemainingPercent)
        recordRecentUsage(freshSnapshot)
        recordWorkload(freshSnapshot)
        snapshot = freshSnapshot
        self.now = now
        clearInvalidIdlePlan()
        updatePaceGuidance()
        persistRecentUsage(for: freshSnapshot)
        if shouldAlert, let accountID = freshSnapshot.accountID {
            if let creditConsumptionAlert {
                creditConsumptionAlert()
            } else {
                UsageCreditAlertPresenter.shared.show { [weak self] duration in
                    self?.snoozeCreditConsumptionAlert(for: accountID, duration: duration)
                }
            }
        }
        if didResetUsage { usageResetAlert() }
        checkBankedResetReminders()
    }

    private func recordRecentUsage(_ snapshot: PaceSnapshot) {
        if recentUsage == nil {
            recentUsage = RecentUsage(snapshot)
        } else {
            recentUsage?.record(snapshot)
        }
    }

    private func updatePaceGuidance() {
        guard let snapshot, let estimate = paceEstimate, let deadline = plannedStoppingTime else {
            recentUsage?.guidance = nil
            return
        }
        let date = snapshot.fetchedAt
        let position = estimate.remainingPercent - snapshot.weeklyWindow.evenPacePercent(at: date, stoppingAt: deadline)
        if recentUsage?.guidance == nil {
            recentUsage?.guidance = PaceGuidanceHistory(position: position, rateRatio: estimate.rateRatio, deadline: deadline, at: date)
        } else {
            recentUsage?.guidance?.record(position: position, rateRatio: estimate.rateRatio, deadline: deadline, at: date,
                                          maximumReadingGap: 2 * autoRefreshInterval)
        }
    }

    private func persistRecentUsage(for snapshot: PaceSnapshot) {
        if let accountID = snapshot.accountID, !accountID.isEmpty,
           let recentUsage, let data = try? JSONEncoder().encode(recentUsage) {
            defaults.set(data, forKey: Self.recentUsageKey)
        } else {
            defaults.removeObject(forKey: Self.recentUsageKey)
        }
    }

    func checkBankedResetReminders() {
        guard let snapshot else { return }
        // A failed refresh must not silence a known expiration. Label uncertain availability.
        let age = now.timeIntervalSince(snapshot.fetchedAt)
        guard age >= 0 else { return }
        let warnings = availableBankedResetCredits.compactMap { credit -> BankedResetExpiryWarning? in
            guard credit.resetType.caseInsensitiveCompare("codexRateLimits") == .orderedSame,
                  let expiresAt = credit.expiresAt else { return nil }
            let seconds = expiresAt.timeIntervalSince(now)
            guard seconds > 0, seconds <= 12 * 3_600 else { return nil }
            return BankedResetExpiryWarning(creditID: credit.id, expiresAt: expiresAt,
                                           hoursRemaining: Int(ceil(seconds / 3_600)),
                                           availabilityIsLastKnown: errorMessage != nil || age > 2 * autoRefreshInterval)
        }
        let shouldPresent = bankedResetReminders.recordDue(warnings, accountID: snapshot.accountID, now: now)
        bankedResetWarning(warnings, shouldPresent)
    }

    private func shouldAlertForUsageReset(_ fresh: PaceSnapshot) -> Bool {
        // Use the raw percentage: rounding or clamping must not imply a full reset.
        guard (0...100).contains(fresh.weeklyWindow.usedPercent),
              fresh.weeklyWindow.resetsAt > fresh.fetchedAt else { return false }

        let key = fresh.accountID.flatMap { $0.isEmpty ? nil : "\(Self.usageResetReadingKey).\($0)" }
        let stored = key.flatMap { defaults.data(forKey: $0) }
            .flatMap { try? JSONDecoder().decode(UsageResetReading.self, from: $0) }
        let previous = lastUsageResetReading.flatMap {
            $0.accountID == fresh.accountID ? $0.reading : nil
        }
        let baseline = [stored, previous].compactMap { $0 }
            .filter { (0...100).contains($0.usedPercent) }
            .max { $0.fetchedAt < $1.fetchedAt }

        // Do not let duplicate or out-of-order readings rearm the alert.
        if let baseline, fresh.fetchedAt <= baseline.fetchedAt { return false }
        lastUsageResetReading = (fresh.accountID, UsageResetReading(fresh))
        if let key, let data = try? JSONEncoder().encode(UsageResetReading(fresh)) {
            defaults.set(data, forKey: key)
        }
        return fresh.weeklyWindow.usedPercent == 0 && (baseline?.usedPercent ?? 0) > 0
    }

    func snoozeCreditConsumptionAlert(for accountID: String, duration: TimeInterval = 30 * 60, at now: Date = Date()) {
        let snoozeKey = "\(Self.creditConsumptionSnoozeUntilKey).\(accountID)"
        defaults.set(now.addingTimeInterval(duration), forKey: snoozeKey)
    }

    private func shouldAlertForCreditConsumption(_ fresh: PaceSnapshot, interval: CreditBalanceInterval?, now: Date) -> Bool {
        guard let accountID = fresh.accountID, !accountID.isEmpty else { return false }
        if fresh.ordinaryUsageAllowed == true {
            // Only an explicit permission reading confirms that included usage recovered.
            lastCreditAlertWindowByAccount.removeValue(forKey: accountID)
            return false
        }
        guard let interval, interval.end.balance < interval.start.balance else { return false }
        let snoozeKey = "\(Self.creditConsumptionSnoozeUntilKey).\(accountID)"
        if let snoozeUntil = defaults.object(forKey: snoozeKey) as? Date {
            guard now >= snoozeUntil else { return false }
            defaults.removeObject(forKey: snoozeKey)
        } else if lastCreditAlertWindowByAccount[accountID] == fresh.weeklyWindow.resetsAt {
            return false
        }
        lastCreditAlertWindowByAccount[accountID] = fresh.weeklyWindow.resetsAt
        return true
    }

    private func rememberWeeklyUsageRemainingPercent(_ usageRemainingPercent: Double) {
        lastWeeklyUsageRemainingPercent = usageRemainingPercent
        defaults.set(
            usageRemainingPercent,
            forKey: Self.lastWeeklyUsageRemainingPercentKey
        )
    }

    public func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        lastAttempt = Date()
        defer { isRefreshing = false }

        do {
            let freshSnapshot = try await snapshotProvider()
            applyFreshSnapshot(freshSnapshot)
            errorMessage = nil
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}


extension PaceViewModel {
    var existingSharedSettings: [PaceSetting: PaceSettingValue] {
        var values: [PaceSetting: PaceSettingValue] = [:]
        if let apiCredit { values[.apiCredit] = .credit(apiCredit.withoutReminder) }
        if let date = apiCredit?.lastReminderAt { values[.reminder] = .reminder(date) }
        if let manualResetAt { values[.manualReset] = .reset(manualResetAt) }
        if let idlePlan { values[.idlePlan] = .idle(idlePlan) }
        if let creditExpirationNote { values[.creditExpiration] = .expiration(creditExpirationNote.isoDate) }
        return values
    }

    func attachSettingsSync(_ store: any PaceCloudStore) {
        settingsSync = PaceSettingsSync(model: self, defaults: defaults, cloud: store)
        settingsSync?.refresh()
    }

    func applySharedSetting(_ change: SettingChange, for key: PaceSetting) {
        switch (key, change.value) {
        case (.apiCredit, .credit(var record)):
            record.lastReminderAt = sharedReminderAt
            if record != apiCredit { storeAPICredit(record) }
        case (.reminder, .reminder(let date)):
            sharedReminderAt = max(sharedReminderAt ?? date, date)
            if var record = apiCredit, record.lastReminderAt != sharedReminderAt {
                record.lastReminderAt = sharedReminderAt
                storeAPICredit(record)
            }
        case (.creditExpiration, .expiration(let day)):
            if creditExpirationNote?.isoDate != day, let note = CreditExpirationNote(day) { setCreditExpirationNote(note) }
        case (.creditExpiration, .cleared):
            if creditExpirationNote != nil { removeCreditExpirationNote() }
        case (.manualReset, .reset(let date)):
            if date > now {
                if manualResetAt != date {
                    setManualResetAt(date)
                    if (snapshot?.fetchedAt ?? .distantPast) < change.date {
                        defaults.set(change.date, forKey: Self.importedResetEditKey)
                    }
                }
            } else { clearManualReset() }
        case (.manualReset, .cleared): clearManualReset()
        case (.idlePlan, .idle(let plan)):
            if planWindowHasEnded(plan) {
                clearPlannedIdleTime()
                return
            }
            guard idlePlan != plan else { return }
            idlePlan = plan
            if let data = try? JSONEncoder().encode(plan) { defaults.set(data, forKey: Self.idlePlanKey) }
            updatePaceGuidance()
        case (.idlePlan, .cleared): clearPlannedIdleTime()
        default: break
        }
    }

    private func planWindowHasEnded(_ plan: IdlePlan) -> Bool {
        guard let snapshot else { return false }
        if let account = snapshot.accountID, let owner = plan.accountID, owner != account { return false }
        return now >= plan.resetAt && snapshot.weeklyWindow.startedAt >= plan.resetAt
    }
}
