import AppKit
import CodexPaceCore
import CodexPaceUI
import SwiftUI

@main
@MainActor
struct CodexPacePreview {
    private static func patternFixture(_ snapshot: PaceSnapshot) -> WeeklyUsageHistory {
        var readings: [WeeklyUsageReading] = []
        let now = snapshot.fetchedAt
        let start = snapshot.weeklyWindow.startedAt
        for week in (1...5).reversed() {
            let reset = start.addingTimeInterval(-Double(week - 1) * 604800)
            var balance = 100.0
            for i in 0..<672 {
                let date = reset.addingTimeInterval(Double(i - 672) * 900)
                let hour = (i / 4) % 24
                let rate = (15...20).contains(hour) ? 1.1 : hour < 7 ? 0.05 : 0.42
                readings.append(WeeklyUsageReading(date: date, remainingPercent: balance.rounded(), resetsAt: reset))
                balance = max(0, balance - rate / 4)
            }
        }
        let elapsed = max(1, now.timeIntervalSince(start))
        for i in 0...100 {
            let fraction = Double(i) / 100
            readings.append(WeeklyUsageReading(date: start.addingTimeInterval(elapsed * fraction),
                remainingPercent: 100 - (snapshot.weeklyWindow.usedPercent * fraction).rounded(),
                resetsAt: snapshot.weeklyWindow.resetsAt))
        }
        return WeeklyUsageHistory(readings: readings)
    }

    static func main() throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        let outputPath = arguments.first(where: { !$0.hasPrefix("--") })
            ?? "/tmp/codex-pace-preview.png"
        let requestedScreen = arguments.first { $0.hasPrefix("--screen=") }.map { String($0.dropFirst("--screen=".count)) }
        let colorScheme: ColorScheme = arguments.contains("--dark")
            ? .dark
            : .light
        let isLargeDisplay = arguments.contains("--double")
        let spendsCredits = arguments.contains("--spending-credits")
        let showsDates = arguments.contains("--upcoming-dates")
        let usesDateFixtures = showsDates || spendsCredits
        let hasResetOverride = arguments.contains("--reset-override")
        let sustained = arguments.contains("--sustained")
        let reviewsSpacing = arguments.contains("--spacing-review")
        let hasBankedResets = arguments.contains("--banked-resets") || reviewsSpacing || usesDateFixtures
        let showsExpiryAlert = arguments.contains("--expiry-alert")
        let showsUsageResetAlert = arguments.contains("--usage-reset-alert")
        let showsWeeklyTimeline = arguments.contains("--timeline")
        let showsBehindExample = arguments.contains("--behind")
        let requestedUsedPercent = arguments.first { $0.hasPrefix("--used-percent=") }
            .flatMap { Double($0.dropFirst("--used-percent=".count)) }
        let usedPercent = if let requestedUsedPercent, (0...100).contains(requestedUsedPercent) {
            requestedUsedPercent
        } else if arguments.contains("--banked-reset-week") {
            0.0
        } else if spendsCredits || arguments.contains("--zero-usage") {
            100.0
        } else if arguments.contains("--ahead") {
            17.5
        } else if showsBehindExample {
            93.0
        } else {
            18.0
        }
        let now = Date(timeIntervalSince1970: sustained ? 1_798_510_200 : usesDateFixtures ? 1_796_144_400 : 1_787_181_600)
        let requestedTimePercent = arguments.first { $0.hasPrefix("--time-left-percent=") }
            .flatMap { Double($0.dropFirst("--time-left-percent=".count)) }
        let reportedResetAt: Date = if let requestedTimePercent {
            now.addingTimeInterval(requestedTimePercent / 100 * 7 * 86_400)
        } else if sustained {
            now.addingTimeInterval(7 * 86_400 - 160 * 60)
        } else if usesDateFixtures {
            now.addingTimeInterval(3 * 86_400)
        } else if reviewsSpacing {
            now.addingTimeInterval(0.968 * 7 * 86_400)
        } else if showsBehindExample {
            now.addingTimeInterval(6 * 86_400)
        } else if arguments.contains("--banked-reset-week") {
            now.addingTimeInterval(7 * 86_400)
        } else {
            Date(timeIntervalSince1970: 1_787_679_109)
        }
        let firstResetLifetime: TimeInterval = if usesDateFixtures { 11 * 86_400 + 5 * 3_600 }
            else if reviewsSpacing { 12 * 86_400 }
            else if showsBehindExample { 0.718 * 7 * 86_400 }
            else if arguments.contains("--banked-reset-week") { 6 * 86_400 + 4_600 }
            else { 11 * 3_600 }
        let previewResetCredits = [
            RateLimitResetCredit(id: "preview-reset-1", resetType: "codexRateLimits", status: "available",
                grantedAt: now.addingTimeInterval(-24 * 3_600),
                expiresAt: now.addingTimeInterval(firstResetLifetime), title: "Rate-limit reset"),
            RateLimitResetCredit(id: "preview-reset-2", resetType: "codexRateLimits", status: "available",
                grantedAt: now.addingTimeInterval(-24 * 3_600),
                expiresAt: now.addingTimeInterval(usesDateFixtures ? 24 * 86_400 + 12 * 3_600 : showsBehindExample ? 8 * 86_400 : arguments.contains("--banked-reset-week") ? 14 * 86_400 : 35 * 3_600),
                title: "Rate-limit reset"),
        ]
        let snapshot = PaceSnapshot(
            weeklyWindow: UsageWindow(
                usedPercent: usedPercent,
                durationMinutes: 10_080,
                resetsAt: reportedResetAt
            ),
            fetchedAt: now,
            planType: "pro",
            creditBalance: (arguments.contains("--credits") || usesDateFixtures) ? "62500.125" : "0",
            rateLimitResetCredits: hasBankedResets
                ? RateLimitResetCredits(
                    availableCount: usesDateFixtures ? 2 : reviewsSpacing ? 1 : 3,
                    credits: Array(previewResetCredits.prefix(reviewsSpacing ? 1 : 2))
                )
                : nil,
            ordinaryUsageAllowed: spendsCredits ? false : nil,
            accountID: spendsCredits ? "preview" : nil
        )
        let sampleHistory: WeeklyUsageHistory
        if arguments.contains("--empty-history") {
            sampleHistory = WeeklyUsageHistory(readings: [])
        } else if sustained || arguments.contains("--ghost") || arguments.contains("--patterns") {
            let fixture = patternFixture(snapshot)
            if arguments.contains("--ghost-gap") {
                let prior = now.addingTimeInterval(-604800)
                sampleHistory = WeeklyUsageHistory(readings: fixture.readings.filter {
                    abs($0.date.timeIntervalSince(prior)) > 3600
                })
            } else if arguments.contains("--sparse-patterns") {
                var eastern = Calendar(identifier: .gregorian)
                eastern.timeZone = TimeZone(identifier: "America/New_York")!
                sampleHistory = WeeklyUsageHistory(readings: fixture.readings.filter {
                    let hour = eastern.component(.hour, from: $0.date)
                    let age = now.timeIntervalSince($0.date)
                    return !(3...5).contains(hour) && age < (hour >= 19 ? 2 : 5) * 86400
                })
            } else {
                sampleHistory = fixture
            }
        } else {
            sampleHistory = WeeklyUsageHistory(readings: (0..<84).compactMap { index in
                // Synthetic activity clusters leave actual gaps in the preview.
                guard index % 12 < 7 else { return nil }
                let age = Double(84 - index) * 90 * 60
                let previous = index < 36
                let percent = previous ? 90 - Double(index) * 2 : 100 - Double(index - 36) * usedPercent / 48
                return WeeklyUsageReading(date: now.addingTimeInterval(-age), remainingPercent: percent,
                                          resetsAt: previous ? reportedResetAt.addingTimeInterval(-7 * 86_400) : reportedResetAt)
            })
        }
        let defaultsSuiteName = "CodexPacePreview.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsSuiteName)!
        defer { defaults.removePersistentDomain(forName: defaultsSuiteName) }
        let recentBurnRate = arguments.first { $0.hasPrefix("--recent-burn-per-hour=") }
            .flatMap { Double($0.dropFirst("--recent-burn-per-hour=".count)) }
        let showsGaugeHistory = spendsCredits && arguments.contains("--gauge-history")
        let creditBaseline = spendsCredits ? PaceSnapshot(weeklyWindow: snapshot.weeklyWindow,
            fetchedAt: now.addingTimeInterval(showsGaugeHistory ? -112 : -15),
            creditBalance: showsGaugeHistory ? "62544.575" : "62503.875",
            ordinaryUsageAllowed: false, accountID: "preview") : nil
        let earlierSnapshot = creditBaseline ?? recentBurnRate.flatMap { rate -> PaceSnapshot? in
            guard (0...usedPercent).contains(rate) else { return nil }
            return PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: usedPercent - rate,
                durationMinutes: snapshot.weeklyWindow.durationMinutes, resetsAt: reportedResetAt),
                fetchedAt: now.addingTimeInterval(-3_600))
        }
        let model = PaceViewModel(
            snapshot: sustained ? nil : earlierSnapshot ?? snapshot,
            now: now,
            pollingEnabled: false,
            defaults: defaults,
            appBuildInfo: AppBuildInfo(
                version: ApplicationVersion.current,
                build: "29",
                sourceRevision: "5e5cebda2253db729256233ba8ceee78ea809db0",
                sourceState: "clean"
            ),
            latestRevisionProvider: { "5e5cebda2253db729256233ba8ceee78ea809db0" },
            creditConsumptionAlert: {},
            usageResetAlert: {},
            bankedResetWarning: { _, _ in }
        )
        if sustained {
            // Feed the same two-hour detector as the live chart, including confirmation.
            for minute in (1...135).reversed() {
                let age = Double(minute) / 60
                let spent = min(age, 1) * 7 + max(0, age - 1) * 4
                let window = UsageWindow(usedPercent: max(0, usedPercent - spent),
                                         durationMinutes: 10080, resetsAt: reportedResetAt)
                let reading = PaceSnapshot(weeklyWindow: window, fetchedAt: now.addingTimeInterval(-age * 3600))
                model.applyFreshSnapshot(reading, now: reading.fetchedAt)
            }
        }
        if showsGaugeHistory {
            for (age, balance) in [(96.0, "62544.575"), (80.0, "62518.575"), (64.0, "62513.075"),
                                   (48.0, "62507.675"), (32.0, "62507.675")] {
                let reading = PaceSnapshot(weeklyWindow: snapshot.weeklyWindow, fetchedAt: now.addingTimeInterval(-age),
                                           creditBalance: balance, ordinaryUsageAllowed: false, accountID: "preview")
                model.applyFreshSnapshot(reading, now: reading.fetchedAt)
            }
        }
        if sustained || earlierSnapshot != nil { model.applyFreshSnapshot(snapshot, now: now) }
        if arguments.contains("--credits") || usesDateFixtures {
            model.setCreditExpirationNote(CreditExpirationNote("2026-12-31")!)
        }
        if arguments.contains("--api-credits") {
            model.saveAPICredit(balance: 123.45, expiration: CreditExpirationNote("2026-12-31"), confirmBalance: true)
        }
        if sustained && !hasResetOverride {
            model.setManualResetAt(now.addingTimeInterval(21 * 3600 + 50 * 60))
        } else if hasResetOverride {
            model.setManualResetAt(now.addingTimeInterval(showsDates ? 7 * 3_600 : 11 * 3_600))
        }
        if let hours = arguments.first(where: { $0.hasPrefix("--idle-hours=") })
            .flatMap({ Double($0.dropFirst("--idle-hours=".count)) }) {
            model.setPlannedIdleHours(hours)
        }
        if arguments.contains("--resizable-window") {
            // Exercise a real SwiftUI Window scene, including its native size
            // negotiation, with isolated sample readings and no account polling.
            ResizablePacePreviewApp.model = model
            ResizablePacePreviewApp.main()
            return
        }
        let workload: WorkloadHistory?
        if arguments.contains("--quiet-hours") || (arguments.contains("--forecast-details") && arguments.contains("--workload")) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "America/New_York")!
            let schedule = [0..<0, 6..<10, 5..<7, 0..<4, 0..<0, 19..<23, 4..<9]
            let hours = (1...2016).compactMap { i -> WorkloadHour? in
                let date = now.addingTimeInterval(-Double(i) * 3600)
                let day = calendar.component(.weekday, from: date) - 1
                guard !schedule[day].contains(calendar.component(.hour, from: date)) else { return nil }
                return WorkloadHour(date: date, updates: 1, fresh: 100, cached: 0, output: 10, reasoning: 0, exhausted: 0)
            }
            workload = WorkloadHistory(hours: hours, asOf: now)
        } else {
            workload = arguments.contains("--workload") ? WorkloadHistory(
                hours: (0..<240).filter { $0 % 13 < 9 }.map { i in
                    WorkloadHour(date: now.addingTimeInterval(-Double(i) * 3600), updates: 10 + i,
                                 fresh: 4000 * i, cached: 80000 * i, output: 300 * i, reasoning: 80 * i,
                                 exhausted: i >= 48 && i < 120 ? 10 + i : 0)
                }, skipped: arguments.contains("--skipped") ? 2 : 0, asOf: now, creditChange: -1200.5) : nil
        }
        let content = (arguments.contains("--credit-alert")
            ? AnyView(UsageCreditConsumptionAlertView(dismiss: {}, snooze: { _ in }))
            : showsExpiryAlert ? AnyView(BankedResetExpiryAlertView(warnings: [
                BankedResetExpiryWarning(creditID: "preview-reset", expiresAt: now.addingTimeInterval(3_600), hoursRemaining: 1)
            ], dismiss: {}))
            : showsUsageResetAlert ? AnyView(UsageResetAlertView(dismiss: {}))
            : arguments.contains("--forecast-details") ? AnyView(ForecastDetails(
                history: sampleHistory, snapshot: snapshot, model: model, workload: workload))
            : arguments.contains("--patterns") ? AnyView(UsagePatternsView(history: sampleHistory, snapshot: snapshot, model: model, previewWorkload: workload, previewQuietHours: arguments.contains("--quiet-hours")))
            : AnyView(PaceMenuView(
            model: model,
            isLargeDisplay: .constant(isLargeDisplay),
            showsWeeklyTimelineInitially: showsWeeklyTimeline,
            maximumHeight: arguments.contains("--short-screen") ? 500 : .infinity,
            initialComparison: showsDates ? .upcomingDates :
                arguments.contains("--history") ? .history : arguments.contains("--two-bars") ? .bars : nil,
            fixedHistory: sampleHistory,
            popOutAction: {}
        )))
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, colorScheme)
            .accentColor(arguments.contains("--alternate-accent") ? .red : nil)
        if arguments.contains("--credit-alert") || showsUsageResetAlert || showsExpiryAlert || arguments.contains("--native") || requestedScreen != nil {
            // Native hosting also captures scroll views and macOS buttons that ImageRenderer omits.
            let app = NSApplication.shared
            app.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
            let view = NSHostingView(rootView: content)
            let window = NSPanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            if let requestedScreen {
                guard let screen = NSScreen.screens.first(where: { $0.localizedName == requestedScreen }) else {
                    throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "Display “\(requestedScreen)” is unavailable."])
                }
                window.setFrameTopLeftPoint(NSPoint(x: screen.visibleFrame.midX - view.fittingSize.width / 2,
                                                    y: screen.visibleFrame.maxY - 60))
            }
            window.orderFront(nil)
            defer { window.close() }
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            window.setContentSize(view.fittingSize)
            view.layoutSubtreeIfNeeded()
            if let screen = window.screen {
                print("Hosted on \(screen.localizedName), backing scale \(window.backingScaleFactor)")
            }
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                throw CocoaError(.fileWriteUnknown)
            }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try png.write(to: URL(fileURLWithPath: outputPath))
            print(outputPath)
            return
        }
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        if arguments.contains("--constrained-height") {
            renderer.proposedSize = ProposedViewSize(width: nil, height: isLargeDisplay ? 400 : 200)
        }

        guard
            let image = renderer.nsImage,
            let tiff = image.tiffRepresentation,
            let bitmap = NSBitmapImageRep(data: tiff),
            let png = bitmap.representation(using: .png, properties: [:])
        else {
            throw CocoaError(.fileWriteUnknown)
        }

        try png.write(to: URL(fileURLWithPath: outputPath))
        print(outputPath)
    }
}

@MainActor
private struct ResizablePacePreviewApp: App {
    static var model: PaceViewModel!
    @State private var largePreset = false

    var body: some Scene {
        Window("Codex Pace Resize Preview", id: "pace-resize-preview") {
            PaceMainWindowView(model: Self.model, isLargeDisplay: $largePreset)
                .task {
                    while !Task.isCancelled {
                        do { try await Task.sleep(nanoseconds: 1_000_000_000) }
                        catch { return }
                        Self.model.objectWillChange.send()
                    }
                }
        }
        .windowResizability(.automatic)
        .defaultSize(width: 466, height: 380)
    }
}
