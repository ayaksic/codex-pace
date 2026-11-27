import AppKit
import CodexPaceCore
import CodexPaceUI
import SwiftUI

@main
@MainActor
struct CodexPacePreview {
    static func main() throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        let outputPath = arguments.first(where: { !$0.hasPrefix("--") })
            ?? "/tmp/codex-pace-preview.png"
        let requestedScreen = arguments.first { $0.hasPrefix("--screen=") }.map { String($0.dropFirst("--screen=".count)) }
        let colorScheme: ColorScheme = arguments.contains("--dark")
            ? .dark
            : .light
        let isLargeDisplay = arguments.contains("--double")
        let hasResetOverride = arguments.contains("--reset-override")
        let reviewsSpacing = arguments.contains("--spacing-review")
        let hasBankedResets = arguments.contains("--banked-resets") || reviewsSpacing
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
        } else if arguments.contains("--zero-usage") {
            100.0
        } else if arguments.contains("--ahead") {
            17.5
        } else if showsBehindExample {
            93.0
        } else {
            18.0
        }
        let december = arguments.first { $0.hasPrefix("--december=") }
            .map { decemberSnapshot(String($0.dropFirst("--december=".count))) }
        let now = december?.fetchedAt ?? Date(timeIntervalSince1970: 1_787_181_600)
        let requestedTimePercent = arguments.first { $0.hasPrefix("--time-left-percent=") }
            .flatMap { Double($0.dropFirst("--time-left-percent=".count)) }
        let reportedResetAt: Date = if let requestedTimePercent {
            now.addingTimeInterval(requestedTimePercent / 100 * 7 * 86_400)
        } else if reviewsSpacing {
            now.addingTimeInterval(0.968 * 7 * 86_400)
        } else if showsBehindExample {
            now.addingTimeInterval(6 * 86_400)
        } else if arguments.contains("--banked-reset-week") {
            now.addingTimeInterval(7 * 86_400)
        } else {
            Date(timeIntervalSince1970: 1_787_679_109)
        }
        let firstResetLifetime: TimeInterval = if reviewsSpacing { 15 * 86_400 }
            else if showsBehindExample { 0.718 * 7 * 86_400 }
            else if arguments.contains("--banked-reset-week") { 6 * 86_400 + 4_600 }
            else { 11 * 3_600 }
        let previewResetCredits = [
            RateLimitResetCredit(id: "preview-reset-1", resetType: "codexRateLimits", status: "available",
                grantedAt: now.addingTimeInterval(-24 * 3_600),
                expiresAt: now.addingTimeInterval(firstResetLifetime), title: "Rate-limit reset"),
            RateLimitResetCredit(id: "preview-reset-2", resetType: "codexRateLimits", status: "available",
                grantedAt: now.addingTimeInterval(-24 * 3_600),
                expiresAt: now.addingTimeInterval(showsBehindExample ? 8 * 86_400 : arguments.contains("--banked-reset-week") ? 14 * 86_400 : 35 * 3_600),
                title: "Rate-limit reset"),
        ]
        let snapshot = december ?? PaceSnapshot(
            weeklyWindow: UsageWindow(
                usedPercent: usedPercent,
                durationMinutes: 10_080,
                resetsAt: reportedResetAt
            ),
            fetchedAt: now,
            planType: "pro",
            creditBalance: arguments.contains("--credits") ? "62500.125" : "0",
            rateLimitResetCredits: hasBankedResets
                ? RateLimitResetCredits(
                    availableCount: reviewsSpacing ? 1 : 3,
                    credits: Array(previewResetCredits.prefix(reviewsSpacing ? 1 : 2))
                )
                : nil
        )
        let defaultsSuiteName = "CodexPacePreview.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsSuiteName)!
        defer { defaults.removePersistentDomain(forName: defaultsSuiteName) }
        let model = PaceViewModel(
            snapshot: snapshot,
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
        if arguments.contains("--credits") {
            model.setCreditExpirationNote(CreditExpirationNote("2026-12-31")!)
        }
        if hasResetOverride {
            model.setManualResetAt(now.addingTimeInterval(11 * 3_600))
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
        let content = (arguments.contains("--credit-alert")
            ? AnyView(UsageCreditConsumptionAlertView(dismiss: {}, snooze: {}))
            : showsExpiryAlert ? AnyView(BankedResetExpiryAlertView(warnings: [
                BankedResetExpiryWarning(creditID: "preview-reset", expiresAt: now.addingTimeInterval(3_600), hoursRemaining: 1)
            ], dismiss: {}))
            : showsUsageResetAlert ? AnyView(UsageResetAlertView(dismiss: {}))
            : AnyView(PaceMenuView(
            model: model,
            isLargeDisplay: .constant(isLargeDisplay),
            showsWeeklyTimelineInitially: showsWeeklyTimeline,
            maximumHeight: arguments.contains("--short-screen") ? 500 : .infinity,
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

    // December 1 refresh and expiration from the original redemption example.
    private static func decemberSnapshot(_ scenario: String) -> PaceSnapshot {
        let dates = ISO8601DateFormatter()
        let observed = dates.date(from: "2026-11-27T14:08:37-05:00")!
        let redeemed = scenario == "redeemed"
        let fetchedAt = redeemed ? dates.date(from: "2026-11-28T14:23:00-05:00")! : observed
        let refresh = redeemed ? fetchedAt.addingTimeInterval(7 * 86_400)
            : dates.date(from: "2026-12-01T05:00:00-05:00")!
        let expiry = dates.date(from: scenario == "expiry-first" ? "2026-11-28T09:00:00-05:00"
            : "2026-12-01T17:38:00-05:00")!
        let resets = redeemed || scenario == "none" ? [] : [
            RateLimitResetCredit(id: "december-reset", resetType: "codexRateLimits",
                status: "available", grantedAt: observed, expiresAt: expiry)
        ]
        return PaceSnapshot(
            weeklyWindow: UsageWindow(usedPercent: redeemed ? 0 : 77, durationMinutes: 10_080, resetsAt: refresh),
            fetchedAt: fetchedAt, planType: "pro", creditBalance: "0",
            rateLimitResetCredits: RateLimitResetCredits(availableCount: resets.count, credits: resets)
        )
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
