import CodexPaceCore
import Foundation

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

struct AllowancePlan {
    let startsAt: Date
    let deadline: Date
    let availableNow: Double

    func weeklyRefreshFraction(at refresh: Date) -> Double {
        refresh.timeIntervalSince(startsAt) / deadline.timeIntervalSince(startsAt)
    }

    func timeToUseNextAllowance(after weeklyReset: Date) -> String {
        let seconds = deadline.timeIntervalSince(weeklyReset)
        if seconds < 60 {
            return Duration.seconds(seconds.rounded(.up)).formatted(.units(allowed: [.seconds], width: .abbreviated))
        }
        return Duration.seconds((seconds / 60).rounded() * 60)
            .formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated))
    }

    func hourlyRate(activeSeconds: TimeInterval) -> Double? {
        guard activeSeconds > 0 else { return nil }
        return availableNow / (activeSeconds / 3_600)
    }
}

/// Both balances are measured in percentage points of one weekly allowance.
struct RedemptionSchedule {
    struct Option {
        let redeemAt: Date
        let beforePerHour: Double
        let afterPerHour: Double
        let freshHours: Double
    }

    let activeStart: Date
    let refresh: Date
    let remaining: Double
    let usualPerHour: Double?

    init?(window: UsageWindow, reading: Date, now: Date, idleSeconds: TimeInterval) {
        activeStart = now.addingTimeInterval(idleSeconds)
        refresh = window.resetsAt
        remaining = window.usageRemainingPercent
        guard activeStart < refresh, remaining > 0 else { return nil }
        let elapsedHours = (Double(window.durationMinutes) * 60 - refresh.timeIntervalSince(reading)) / 3600
        usualPerHour = elapsedHours > 0 && window.usedPercent > 0 ? window.usedPercent / elapsedHours : nil
    }

    var steadyPerHour: Double {
        (remaining + 100) * 3600 / refresh.timeIntervalSince(activeStart)
    }

    func option(at date: Date) -> Option? {
        let before = date.timeIntervalSince(activeStart) / 3600
        let after = refresh.timeIntervalSince(date) / 3600
        guard before > 0, after > 0 else { return nil }
        return Option(redeemAt: date, beforePerHour: remaining / before,
                      afterPerHour: 100 / after, freshHours: after)
    }

    func option(beforeRate rate: Double) -> Option? {
        option(at: activeStart.addingTimeInterval(remaining / rate * 3600))
    }

    var earlier: Option? {
        let rate = (usualPerHour ?? 0) * 2
        return option(beforeRate: rate > steadyPerHour * 1.1 ? rate : steadyPerHour * 1.5)
    }

    var later: Option? {
        if let usualPerHour, usualPerHour < steadyPerHour * 0.9,
           let usual = option(beforeRate: usualPerHour) { return usual }
        return option(beforeRate: steadyPerHour * 0.75)
    }
}

enum ExpirationRow: Identifiable, Equatable {
    case usageCredits(Date?)
    case bankedReset(RateLimitResetCredit)

    var id: String {
        switch self {
        case .usageCredits: "usage-credits"
        case .bankedReset(let credit): "banked-reset-\(credit.id)"
        }
    }

    var expiresAt: Date? {
        switch self {
        case .usageCredits(let date): date
        case .bankedReset(let credit): credit.expiresAt
        }
    }
}

@MainActor
public final class PaceViewModel: ObservableObject {
    private struct ZeroTarget: Codable {
        let date: Date
        let weeklyReset: Date
        let accountID: String?
    }
    private static let zeroTargetKey = "weeklyZeroTarget"
    @Published private var savedZeroTarget: ZeroTarget?

    var zeroTarget: Date? {
        guard let target = savedZeroTarget, let snapshot,
              target.accountID == snapshot.accountID,
              now < target.weeklyReset,
              target.date < snapshot.weeklyWindow.resetsAt,
              snapshot.weeklyWindow.resetsAt.addingTimeInterval(-Double(snapshot.weeklyWindow.durationMinutes) * 60) < target.date
        else { return nil }
        return target.date
    }

    func setZeroTarget(_ date: Date?) {
        if let date {
            guard let snapshot, date > now, date < snapshot.weeklyWindow.resetsAt else { return }
            let target = ZeroTarget(date: date, weeklyReset: snapshot.weeklyWindow.resetsAt, accountID: snapshot.accountID)
            guard let data = try? JSONEncoder().encode(target) else { return }
            defaults.set(data, forKey: Self.zeroTargetKey)
            savedZeroTarget = target
        } else {
            defaults.removeObject(forKey: Self.zeroTargetKey)
            savedZeroTarget = nil
        }
    }

    var zeroTargetHourlyRate: Double? {
        guard let target = zeroTarget, target > now, let snapshot else { return nil }
        let seconds = target.timeIntervalSince(snapshot.fetchedAt) - plannedIdleSeconds
        guard seconds > 0 else { return nil }
        return snapshot.weeklyWindow.usageRemainingPercent * 3600 / seconds
    }

    var zeroTargetRateMultiple: Double? {
        guard let target = zeroTarget, zeroTargetHourlyRate != nil, let snapshot,
              let usualZero = snapshot.weeklyWindow.projectedRunoutDate(at: snapshot.fetchedAt)
        else { return nil }
        return usualZero.timeIntervalSince(snapshot.fetchedAt) / (target.timeIntervalSince(snapshot.fetchedAt) - plannedIdleSeconds)
    }

    private struct IdlePlan: Codable {
        let seconds: TimeInterval
        let resetAt: Date
        let accountID: String?
        let usedPercent: Double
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
    private static let manualResetAtKey = "manualResetAt"
    private static let lastWeeklyUsageRemainingPercentKey = "lastWeeklyUsageRemainingPercent"

    public static let creditExpirationNoteKey = "usageCreditExpirationNote"
    @Published public private(set) var creditExpirationNote: CreditExpirationNote?

    @Published public private(set) var snapshot: PaceSnapshot?
    @Published public private(set) var now: Date
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var isRefreshing = false
    @Published public private(set) var manualResetAt: Date?
    @Published public private(set) var usageResetCount = 0
    @Published public private(set) var appUpdateStatus: AppUpdateStatus = .notChecked

    public let appBuildInfo: AppBuildInfo

    private var timer: Timer?
    private var lastAttempt: Date?
    private var lastWeeklyUsageRemainingPercent: Double?
    private var lastUpdateCheckAttempt: Date?
    private let snapshotProvider: @Sendable () async throws -> PaceSnapshot
    private let defaults: UserDefaults
    private let latestRevisionProvider: @Sendable () async throws -> String
    private let creditConsumptionAlert: (@MainActor () -> Void)?
    private let usageResetAlert: @MainActor () -> Void
    private let redemptionAlert: @MainActor (Bool) -> Void
    private var anonymousRedemptionWindow: Date?
    private var lastUsageResetReading: (accountID: String?, reading: UsageResetReading)?
    private var lastCreditAlertWindowByAccount: [String: Date] = [:]
    private var bankedResetReminders: BankedResetReminderHistory
    private let bankedResetWarning: @MainActor ([BankedResetExpiryWarning], Bool) -> Void

    public init(
        snapshot: PaceSnapshot? = nil,
        now: Date = Date(),
        pollingEnabled: Bool = true,
        defaults: UserDefaults = .standard,
        appBuildInfo: AppBuildInfo = AppBuildInfo(),
        snapshotProvider: @escaping @Sendable () async throws -> PaceSnapshot = {
            try await Task.detached(priority: .utility) { try CodexRateLimitClient().fetch() }.value
        },
        latestRevisionProvider: @escaping @Sendable () async throws -> String = {
            try await GitHubLatestRevisionClient.shared.latestRevision()
        },
        creditConsumptionAlert: (@MainActor () -> Void)? = nil,
        usageResetAlert: (@MainActor () -> Void)? = nil,
        redemptionAlert: (@MainActor (Bool) -> Void)? = nil,
        bankedResetWarning: (@MainActor ([BankedResetExpiryWarning], Bool) -> Void)? = nil
    ) {
        self.snapshotProvider = snapshotProvider
        self.creditExpirationNote = defaults.string(forKey: Self.creditExpirationNoteKey).flatMap(CreditExpirationNote.init)
        self.snapshot = snapshot
        self.now = now
        self.defaults = defaults
        self.savedZeroTarget = defaults.data(forKey: Self.zeroTargetKey)
            .flatMap { try? JSONDecoder().decode(ZeroTarget.self, from: $0) }
        self.idlePlan = defaults.data(forKey: Self.idlePlanKey)
            .flatMap { try? JSONDecoder().decode(IdlePlan.self, from: $0) }
        self.appBuildInfo = appBuildInfo
        self.latestRevisionProvider = latestRevisionProvider
        self.creditConsumptionAlert = creditConsumptionAlert
        self.usageResetAlert = usageResetAlert ?? {
            UsageResetAlertPresenter.shared.show()
        }
        self.redemptionAlert = redemptionAlert ?? { present in
            if present { UsageResetAlertPresenter.redemption.show() }
            else { UsageResetAlertPresenter.redemption.close() }
        }
        self.bankedResetReminders = BankedResetReminderHistory(defaults: defaults)
        self.bankedResetWarning = bankedResetWarning ?? { warnings, shouldPresent in
            BankedResetExpiryAlertPresenter.shared.update(warnings, shouldPresent: shouldPresent)
        }
        self.lastUsageResetReading = snapshot.map { ($0.accountID, UsageResetReading($0)) }
        self.lastWeeklyUsageRemainingPercent = defaults.object(
            forKey: Self.lastWeeklyUsageRemainingPercentKey
        ) as? Double

        if let storedDate = defaults.object(forKey: Self.manualResetAtKey) as? Date,
           storedDate > now {
            manualResetAt = storedDate
        } else {
            manualResetAt = nil
            defaults.removeObject(forKey: Self.manualResetAtKey)
        }

        if snapshot != nil { clearInvalidIdlePlan() }
        guard pollingEnabled else { return }
        Task { await refresh() }
        Task { await checkForUpdates() }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.now = Date()
                self.clearExpiredManualResetIfNeeded()
                self.clearInvalidIdlePlan()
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
    }

    public func removeCreditExpirationNote() {
        creditExpirationNote = nil
        defaults.removeObject(forKey: Self.creditExpirationNoteKey)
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

    public func checkForUpdates() async {
        guard appUpdateStatus != .checking else { return }
        guard appBuildInfo.canCheckLatestRevision else {
            appUpdateStatus = .developmentBuild
            return
        }

        lastUpdateCheckAttempt = Date()
        appUpdateStatus = .checking
        do {
            let latestRevision = try await latestRevisionProvider()
            if latestRevision == appBuildInfo.sourceRevision {
                appUpdateStatus = .latest
            } else {
                appUpdateStatus = .notLatest(latestRevision: latestRevision)
            }
        } catch {
            appUpdateStatus = .failed
        }
    }

    public var menuBarText: String {
        "\(usageRemainingPercentageText) / \(timeRemainingPercentageText)"
    }

    var usageRemainingPercentageText: String {
        guard let weeklyWindow = effectiveWeeklyWindow else { return "—" }
        return weeklyWindow.usageRemainingPercent.formatted(
            .number.precision(.fractionLength(0)).locale(Locale(identifier: "en_US_POSIX"))
        ) + "%"
    }

    public var timeRemainingPercentageText: String {
        guard let weeklyWindow = effectiveWeeklyWindow else { return "—" }
        let value = weeklyWindow.timeRemainingPercent(at: now)
        return value.formatted(
            .number.precision(.fractionLength(value < 1 ? 2 : 1))
                .locale(Locale(identifier: "en_US_POSIX"))
        ) + "%"
    }

    public var paceText: String {
        if paceMetricState == .onPace { return paceMetricLabel }
        guard let paceMetricValue else { return paceMetricLabel }
        return "\(paceMetricLabel) (\(paceMetricValue))"
    }

    public var paceMetricLabel: String {
        if effectiveWeeklyWindow?.usageRemainingPercent == 0 { return "Stopped" }
        if plannedIdleSeconds > 0 && activeTimeRemainingSeconds == 0 { return "No active time" }
        switch paceMetricState {
        case .ahead:
            return "Speed up"
        case .onPace:
            return "On pace"
        case .behind:
            return "Slow down"
        case nil:
            return "Unavailable"
        }
    }

    public var paceMetricValue: String? {
        if plannedIdleSeconds > 0 && activeTimeRemainingSeconds == 0 { return nil }
        guard effectiveWeeklyWindow?.usageRemainingPercent != 0,
              let delta = currentPaceDelta,
              let state = paceMetricState else { return nil }
        return Self.formattedPaceGap(delta, state: state) + "%"
    }

    static func formattedPaceGap(_ delta: Double, state: PaceState) -> String {
        if state == .onPace { return "0.00" }
        return delta.formatted(
            .number.sign(strategy: .always()).precision(.fractionLength(abs(delta) < 1 ? 2 : 1))
        )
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

    /// Project this allowance from the timestamp of its usage reading.
    /// A timer tick is not a new observation of the consumption rate.
    var projectedWeeklyZero: Date? {
        projectedWeeklyZero(atRateMultiple: 1)
    }

    func projectedWeeklyZero(atRateMultiple multiple: Double) -> Date? {
        guard multiple > 0, multiple.isFinite, let snapshot,
              let usualZero = snapshot.weeklyWindow.projectedRunoutDate(at: snapshot.fetchedAt)
        else { return nil }
        let usageSeconds = usualZero.timeIntervalSince(snapshot.fetchedAt)
        return snapshot.fetchedAt.addingTimeInterval(usageSeconds / multiple + plannedIdleSeconds)
    }

    /// A hypothetical pause consumes any overlapping planned idle time.
    func breakEvenRateMultiple(resumingAt start: Date) -> Double? {
        guard let snapshot, let usualZero = snapshot.weeklyWindow.projectedRunoutDate(at: snapshot.fetchedAt)
        else { return nil }
        let availableFrom = max(start, snapshot.fetchedAt.addingTimeInterval(plannedIdleSeconds))
        let seconds = snapshot.weeklyWindow.resetsAt.timeIntervalSince(availableFrom)
        guard seconds > 0 else { return nil }
        return usualZero.timeIntervalSince(snapshot.fetchedAt) / seconds
    }

    /// Working backward from refresh keeps the cutoff fixed between readings.
    /// At the cutoff the allowance would reach zero exactly as it refreshes.
    var resumeBeforeWeeklyRefresh: Date? {
        guard let snapshot, let zero = projectedWeeklyZero else { return nil }
        let timeNeeded = zero.timeIntervalSince(snapshot.fetchedAt)
        return snapshot.weeklyWindow.resetsAt.addingTimeInterval(-timeNeeded)
    }

    public var projectedRunoutAt: Date? {
        // The observed consumption rate belongs to the actual server window;
        // target-relative pace guidance uses effectiveWeeklyWindow separately.
        guard paceMetricState == .behind,
              let weeklyWindow = snapshot?.weeklyWindow,
              let projectionAt = nextRefreshAt,
              weeklyWindow.usageRemainingPercent > 0 else { return nil }
        return weeklyWindow.projectedRunoutDate(at: projectionAt)?
            .addingTimeInterval(plannedIdleSeconds)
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

    /// The headline state uses the same precision as its displayed value.
    /// Exact timing details continue to use `currentPaceState` so small margins remain visible.
    public var paceMetricState: PaceState? {
        guard let delta = currentPaceDelta else { return nil }
        return Self.displayedPaceState(delta: delta)
    }

    static func displayedPaceState(delta: Double) -> PaceState {
        let scale: Double = abs(delta) < 1 ? 100 : 10
        let displayedDelta = (delta * scale).rounded(.toNearestOrEven) / scale
        if displayedDelta == 0 { return .onPace }
        return displayedDelta > 0 ? .ahead : .behind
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
        return remaining.rounded(.toNearestOrEven) < 2 ? 15 : 60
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

    public var resetCountdownTarget: ResetCountdownTarget? {
        guard let naturalResetAt = snapshot?.weeklyWindow.resetsAt else { return nil }
        var target = ResetCountdownTarget(date: naturalResetAt, kind: .natural)

        if let manualResetAt, manualResetAt > now, manualResetAt < target.date {
            target = ResetCountdownTarget(date: manualResetAt, kind: .manualEstimate)
        }

        if let earliestExpiry = earliestBankedResetExpiry, earliestExpiry < target.date {
            target = ResetCountdownTarget(date: earliestExpiry, kind: .bankedResetExpiry)
        }

        return target
    }

    private var earliestBankedResetExpiry: Date? {
        guard availableBankedResetCount > 0 else { return nil }
        return availableBankedResetCredits.first {
            $0.expiresAt != nil && $0.resetType.caseInsensitiveCompare("codexRateLimits") == .orderedSame
        }?.expiresAt
    }

    /// A refresh adds one spendable allowance only when it falls strictly
    /// inside the plan. A later expiration belongs to a future weekly window.
    var allowancePlan: AllowancePlan? {
        guard let window = snapshot?.weeklyWindow, window.resetsAt > now,
              let expiry = earliestBankedResetExpiry,
              !isManualResetActive, expiry > window.resetsAt,
              expiry < window.resetsAt.addingTimeInterval(Double(window.durationMinutes) * 60)
        else { return nil }
        return AllowancePlan(startsAt: window.resetsAt.addingTimeInterval(-Double(window.durationMinutes) * 60),
                             deadline: expiry, availableNow: window.usageRemainingPercent)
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

    /// Dated rows come first, earliest expiration first. Preserve the existing
    /// order for ties and undated rows, keeping the credit editor discoverable.
    var visibleExpirationRows: [ExpirationRow] {
        let bankedCredits = availableBankedResetCount > 0 ? visibleBankedResetCredits : []
        let rows = [ExpirationRow.usageCredits(creditExpirationAt)]
            + bankedCredits.map(ExpirationRow.bankedReset)
        return rows.sorted { ($0.expiresAt ?? .distantFuture) < ($1.expiresAt ?? .distantFuture) }
    }

    public func setManualResetAt(_ date: Date) {
        guard date > now else { return }
        manualResetAt = date
        defaults.set(date, forKey: Self.manualResetAtKey)
        clearInvalidIdlePlan()
        if let usageRemainingPercent = snapshot?.weeklyWindow.usageRemainingPercent {
            rememberWeeklyUsageRemainingPercent(usageRemainingPercent)
        }
    }

    public func clearManualReset() {
        manualResetAt = nil
        defaults.removeObject(forKey: Self.manualResetAtKey)
        clearInvalidIdlePlan()
    }

    /// A manual budget of idle time still ahead, scoped to this account and usage window.
    /// It does not infer sleep or subtract breaks that have already happened.
    public var plannedIdleSeconds: TimeInterval {
        guard let plan = idlePlan, snapshot != nil, !isIdlePlanInvalid
        else { return 0 }
        return min(plan.seconds, remainingTargetSeconds)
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
                            accountID: snapshot.accountID, usedPercent: snapshot.weeklyWindow.usedPercent)
        idlePlan = plan
        if let data = try? JSONEncoder().encode(plan) {
            defaults.set(data, forKey: Self.idlePlanKey)
        }
    }

    public func clearPlannedIdleTime() {
        idlePlan = nil
        defaults.removeObject(forKey: Self.idlePlanKey)
    }

    private func clearInvalidIdlePlan() {
        // A relaunch may take several timer ticks to fetch its first reading.
        guard snapshot != nil else { return }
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

    func applyFreshSnapshot(_ freshSnapshot: PaceSnapshot, now: Date = Date()) {
        if let snapshot, snapshot.accountID == freshSnapshot.accountID,
           freshSnapshot.fetchedAt < snapshot.fetchedAt { return }
        errorMessage = nil
        let usageRemainingPercent = freshSnapshot.weeklyWindow.usageRemainingPercent
        if isManualResetActive,
           let lastWeeklyUsageRemainingPercent,
           lastWeeklyUsageRemainingPercent < 100,
           usageRemainingPercent == 100 {
            clearManualReset()
        }

        let shouldAlert = shouldAlertForCreditConsumption(freshSnapshot, now: now)
        let didResetUsage = shouldAlertForUsageReset(freshSnapshot)
        if didResetUsage || ((snapshot?.weeklyWindow.usedPercent ?? 0) > 0 && freshSnapshot.weeklyWindow.usedPercent == 0) {
            if savedZeroTarget?.accountID == freshSnapshot.accountID { setZeroTarget(nil) }
            clearPlannedIdleTime()
            usageResetCount += 1
        }
        rememberWeeklyUsageRemainingPercent(usageRemainingPercent)
        snapshot = freshSnapshot
        self.now = now
        clearInvalidIdlePlan()
        if shouldAlert, let accountID = freshSnapshot.accountID {
            if let creditConsumptionAlert {
                creditConsumptionAlert()
            } else {
                UsageCreditAlertPresenter.shared.show { [weak self] in
                    self?.snoozeCreditConsumptionAlert(for: accountID)
                }
            }
        }
        if didResetUsage { usageResetAlert() }
        checkBankedResetReminders()
        updateRedemptionAlert(freshSnapshot, now: now)
    }

    private func updateRedemptionAlert(_ fresh: PaceSnapshot, now: Date) {
        let window = fresh.weeklyWindow
        // The reset detector has already validated and ordered this account's reading.
        guard let latest = lastUsageResetReading, latest.accountID == fresh.accountID,
              latest.reading.fetchedAt == fresh.fetchedAt, latest.reading.usedPercent == window.usedPercent,
              fresh.fetchedAt <= now, window.resetsAt > now else { return }
        let key = fresh.accountID.flatMap { $0.isEmpty ? nil : "redeemNow.window.\($0)" }
        let alertedUntil: Date? = if let key { defaults.object(forKey: key) as? Date }
                                  else { anonymousRedemptionWindow }
        guard window.usedPercent == 100 else {
            if let key, alertedUntil != nil { defaults.removeObject(forKey: key) }
            if key == nil { anonymousRedemptionWindow = nil }
            redemptionAlert(false)
            return
        }

        // The server may report available resets without returning every detail.
        let details = fresh.rateLimitResetCredits?.credits ?? []
        let available = availableBankedResetCount > 0 && (
            availableBankedResetCredits.contains { $0.resetType.caseInsensitiveCompare("codexRateLimits") == .orderedSame }
                || availableBankedResetCount > details.count
        )
        guard available else { redemptionAlert(false); return }
        // A small deadline correction while exhausted is still the same episode.
        let windowStart = window.resetsAt.addingTimeInterval(-Double(window.durationMinutes) * 60)
        if let alertedUntil, windowStart < alertedUntil { return }
        if let key { defaults.set(window.resetsAt, forKey: key) }
        else { anonymousRedemptionWindow = window.resetsAt }
        redemptionAlert(true)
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

    func snoozeCreditConsumptionAlert(for accountID: String, at now: Date = Date()) {
        let snoozeKey = "\(Self.creditConsumptionSnoozeUntilKey).\(accountID)"
        defaults.set(now.addingTimeInterval(30 * 60), forKey: snoozeKey)
    }

    private func shouldAlertForCreditConsumption(_ fresh: PaceSnapshot, now: Date) -> Bool {
        guard let accountID = fresh.accountID, !accountID.isEmpty else { return false }
        if fresh.ordinaryUsageAllowed == true {
            // Only an explicit permission reading confirms that included usage recovered.
            lastCreditAlertWindowByAccount.removeValue(forKey: accountID)
            return false
        }
        guard fresh.ordinaryUsageAllowed == false,
              fresh.weeklyWindow.usageRemainingPercent == 0,
              fresh.weeklyWindow.resetsAt > fresh.fetchedAt,
              let previous = snapshot,
              previous.accountID == accountID,
              previous.weeklyWindow.resetsAt == fresh.weeklyWindow.resetsAt,
              fresh.fetchedAt > previous.fetchedAt,
              let previousBalance = creditBalanceValue(previous.creditBalance),
              let balance = creditBalanceValue(fresh.creditBalance),
              balance < previousBalance else {
            return false
        }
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

    private func creditBalanceValue(_ raw: String?) -> Decimal? {
        guard let raw, UsageCreditBalance.formatted(raw) != nil,
              let value = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")),
              !value.isNaN else { return nil }
        return value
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
