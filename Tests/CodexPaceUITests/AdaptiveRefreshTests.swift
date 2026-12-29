import AppKit
import SwiftUI
import Combine
import CodexPaceCore
import Foundation
import Testing
@testable import CodexPaceUI

@MainActor
@Test(arguments: [0.0, 97.0, 98.0, 98.49, 98.5, 98.51, 99.0, 99.6, 100.0])
func adaptiveRefreshMatchesDisplayedRemainingUsage(usedPercent: Double) {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let snapshot = PaceSnapshot(
        weeklyWindow: UsageWindow(usedPercent: usedPercent, durationMinutes: 10_080,
                                  resetsAt: now.addingTimeInterval(3_600)),
        fetchedAt: now
    )
    let model = PaceViewModel(snapshot: snapshot, now: now, pollingEnabled: false)
    let fast = model.menuBarText.hasPrefix("1% / ") || model.menuBarText.hasPrefix("0% / ")
    let expected: TimeInterval = fast ? 15 : 60
    #expect(model.autoRefreshInterval == expected)
    #expect(model.nextRefreshAt == now.addingTimeInterval(expected))
    #expect(!model.isAutoRefreshDue(at: now.addingTimeInterval(expected - 1)))
    #expect(model.isAutoRefreshDue(at: now.addingTimeInterval(expected)))
    #expect(model.nextRefreshCountdownFields == DurationFields(
        hours: 0, minutes: fast ? 0 : 1, seconds: fast ? 15 : 0
    ))
}

@MainActor
@Test func refreshIntervalReturnsToNormalAfterUsageResets() {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let suiteName = "AdaptiveRefreshTests.\(UUID())"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let model = PaceViewModel(now: now, pollingEnabled: false, defaults: defaults,
                              usageResetAlert: {})
    #expect(model.autoRefreshInterval == 60)
    #expect(model.nextRefreshAt == nil)
    #expect(model.isAutoRefreshDue(at: now))
    for (index, used) in [98.0, 99.0, 100.0, 0.0, 98.0].enumerated() {
        let readingAt = now.addingTimeInterval(Double(index) * 60)
        model.applyFreshSnapshot(PaceSnapshot(
            weeklyWindow: UsageWindow(usedPercent: used, durationMinutes: 10_080,
                                      resetsAt: now.addingTimeInterval(7 * 86_400)),
            fetchedAt: readingAt
        ), now: readingAt)
        #expect(model.autoRefreshInterval == (used >= 99 ? 15 : 60))
        #expect(model.nextRefreshAt == readingAt.addingTimeInterval(used >= 99 ? 15 : 60))
    }
}

@Test(arguments: [
    "GET /usage failed: 504 Gateway Timeout; content-type=text/html; charset=UTF-8; body=<html>",
    "403 Forbidden; Content-Type: TEXT/HTML",
    "502 Bad Gateway; body=\n<!DOCTYPE html",
    "503 unavailable\n<HTML lang=\"en\"><body>Unavailable</body>",
    "Unexpected response: <div class=\"error\">Proxy failure</div>",
    "body=<html lang=",
    "Content-Type: application/xhtml+xml"
])
func htmlUsageErrorsHideResponseDetails(message: String) {
    #expect(CodexRateLimitClientError.rpcError(message).errorDescription ==
            "Usage service temporarily unavailable.")
}

@Test func plainUsageErrorsKeepActionableDetails() {
    #expect(CodexRateLimitClientError.rpcError("Please sign in again. Missing <token>.").errorDescription ==
            "Codex returned an error: Please sign in again. Missing <token>.")
}

@MainActor
@Test func htmlRefreshFailureClearsWithFreshUsage() async throws {
    let now = Date()
    let suite = "AdaptiveRefreshTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let snapshot = PaceSnapshot(
        weeklyWindow: UsageWindow(usedPercent: 45, durationMinutes: 10_080,
                                  resetsAt: now.addingTimeInterval(3_600)),
        fetchedAt: now
    )
    let model = PaceViewModel(snapshot: snapshot, now: now, pollingEnabled: false, defaults: defaults,
                              snapshotProvider: { throw CodexRateLimitClientError.rpcError("504 <html>") })
    await model.refresh()
    #expect(model.errorMessage == "Usage service temporarily unavailable. Retrying automatically.")
    #expect(model.snapshot?.weeklyWindow.usedPercent == 45)
    #expect(!model.hasCurrentUsageReading)
    #expect(model.nextRefreshAt != nil)
    let renderer = ImageRenderer(content: PaceMenuView(model: model, isLargeDisplay: .constant(false)))
    let image = try #require(renderer.nsImage)
    #expect(image.size.width == PaceMenuLayout.width)
    model.applyFreshSnapshot(snapshot, now: now)
    #expect(model.errorMessage == nil)
    #expect(model.hasCurrentUsageReading)
}

@MainActor
@Test func failedRefreshKeepsFastRetryBasedOnLastAttempt() async {
    let now = Date()
    let model = PaceViewModel(
        snapshot: PaceSnapshot(
            weeklyWindow: UsageWindow(usedPercent: 99, durationMinutes: 10_080,
                                      resetsAt: now.addingTimeInterval(3_600)),
            fetchedAt: now
        ), now: now, pollingEnabled: false,
        snapshotProvider: { throw CodexRateLimitClientError.responseTimedOut }
    )
    await model.refresh()
    #expect(model.errorMessage != nil)
    #expect(model.autoRefreshInterval == 15)
    let next = model.nextRefreshAt!
    #expect(next >= now.addingTimeInterval(15))
    #expect(!model.isAutoRefreshDue(at: next.addingTimeInterval(-1)))
    #expect(model.isAutoRefreshDue(at: next))
    #expect(!model.isRefreshing)
}

@Test(arguments: [15.0, 60.0]) @MainActor
func refreshDialTracksFractionalSecondsAndClampsAtDeadline(interval: TimeInterval) {
    let deadline = Date(timeIntervalSince1970: 2_000_000_000)
    func fraction(_ seconds: Double) -> Double {
        RefreshDial.remaining(at: deadline.addingTimeInterval(-seconds), deadline: deadline, interval: interval)
    }
    #expect(fraction(interval + 1) == 1)
    #expect(fraction(interval / 2) == 0.5)
    #expect(fraction(0.25) == 0.25 / interval)
    #expect(fraction(-1) == 0)
}

@MainActor @Test(arguments: [15.0, 60.0])
func refreshSweepPreservesPhaseAndReschedulesForANewDeadline(interval: TimeInterval) throws {
    _ = NSApplication.shared
    let view = RefreshSweepView(frame: NSRect(x: 0, y: 0, width: 64, height: 64))
    let deadline = Date().addingTimeInterval(interval / 2)
    view.configure(deadline: deadline, interval: interval)
    view.layoutSubtreeIfNeeded()
    let layers = try #require(view.layer?.sublayers)
    let arc = try #require(layers.first as? CAShapeLayer)
    let hand = try #require(layers.dropFirst().first)
    let sweep = try #require(arc.animation(forKey: "sweep") as? CABasicAnimation)
    let turn = try #require(hand.animation(forKey: "sweep") as? CABasicAnimation)
    #expect(sweep.keyPath == "strokeStart")
    #expect(turn.keyPath == "transform.rotation.z")
    #expect(sweep.beginTime == turn.beginTime)
    #expect(sweep.duration == interval)
    #expect(turn.duration == interval)
    #expect(abs(sweep.beginTime + interval - CACurrentMediaTime() - deadline.timeIntervalSinceNow) < 0.02)
    #expect(arc.strokeStart == 1)
    view.configure(deadline: deadline, interval: interval)
    #expect(arc.animation(forKey: "sweep")?.beginTime == sweep.beginTime)
    view.configure(deadline: deadline.addingTimeInterval(2), interval: interval)
    let updated = try #require(arc.animation(forKey: "sweep"))
    #expect(abs(updated.beginTime - sweep.beginTime - 2) < 0.02)
}

@MainActor @Test func dashboardUpdatesAreIndependentAndResumeOnShow() {
    let window = DashboardUpdates()
    let popover = DashboardUpdates()
    var updates = 0
    var menuUpdates = 0
    let first = window.objectWillChange.sink { updates += 1 }
    let second = popover.objectWillChange.sink { menuUpdates += 1 }
    defer { first.cancel(); second.cancel() }
    window.visible = false
    let hiddenCount = updates
    for _ in 0..<10 {
        window.modelChanged()
        popover.modelChanged()
    }
    #expect(updates == hiddenCount)
    #expect(menuUpdates == 10)
    window.visible = true
    #expect(updates == hiddenCount + 1)
    window.modelChanged()
    #expect(updates == hiddenCount + 2)
}

@MainActor @Test func hiddenDashboardKeepsRefreshAndRestoresBothAnimations() async throws {
    _ = NSApplication.shared
    let suite = "DashboardVisibility.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date()
    let end = now.addingTimeInterval(400_000)
    let snapshot = PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: 20, durationMinutes: 10_080,
                                                          resetsAt: end), fetchedAt: now)
    let fresh = PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: 37, durationMinutes: 10_080,
                                                       resetsAt: end), fetchedAt: now.addingTimeInterval(1))
    let model = PaceViewModel(snapshot: snapshot, now: now, defaults: defaults,
                              snapshotProvider: { snapshot }, latestRevisionProvider: { "fixture" })
    let host = NSHostingView(rootView: PaceMenuView(model: model, initialComparison: .timeline,
                                                    fixedHistory: WeeklyUsageHistory(readings: [])))
    let panel = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.contentView = host
    defer { panel.orderOut(nil) }
    func contains(_ type: NSView.Type, in view: NSView) -> Bool {
        view.isKind(of: type) || view.subviews.contains { contains(type, in: $0) }
    }
    func expectAnimations(_ expected: Bool) async throws {
        for _ in 0..<50 {
            try await Task.sleep(for: .milliseconds(20))
            if contains(RefreshSweepView.self, in: host) == expected &&
                contains(ReelView.self, in: host) == expected { return }
        }
        #expect(contains(RefreshSweepView.self, in: host) == expected)
        #expect(contains(ReelView.self, in: host) == expected)
    }
    panel.orderFrontRegardless()
    try await expectAnimations(!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    panel.orderOut(nil)
    try await expectAnimations(false)
    model.applyFreshSnapshot(fresh, now: fresh.fetchedAt)
    #expect(model.menuBarText.hasPrefix("63% / "))
    #expect(model.hasLiveClock)
    panel.orderFrontRegardless()
    try await expectAnimations(!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
}

@MainActor @Test func menuBarPublishesOnlyChangedLabelsAfterModelWrites() async throws {
    let suite = "MenuBarPresentation.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let start = Date(timeIntervalSince1970: 2_000_000_000)
    func snapshot(_ used: Double) -> PaceSnapshot {
        PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: used, durationMinutes: 10_080,
                                               resetsAt: start.addingTimeInterval(302_400)),
                     fetchedAt: start)
    }
    func settle() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
    let model = PaceViewModel(snapshot: snapshot(25), now: start, pollingEnabled: false, defaults: defaults)
    let menu = MenuBarPresentation(model: model)
    var changes = 0
    let subscription = menu.objectWillChange.sink { changes += 1 }
    defer { subscription.cancel() }
    #expect(menu.label.text == "75% / 50.0%")
    for tick in 1...3 {
        model.updateClock(at: start.addingTimeInterval(Double(tick)))
        await settle()
    }
    #expect(changes == 0)
    model.updateClock(at: start.addingTimeInterval(605))
    await settle()
    #expect(changes == 1)
    #expect(menu.label.text == "75% / 49.9%")
    model.applyFreshSnapshot(snapshot(26), now: start)
    model.applyFreshSnapshot(snapshot(27), now: start)
    await settle()
    #expect(changes == 2)
    #expect(menu.label.text == "73% / 50.0%")
    #expect(menu.label.accessibilityLabel == model.menuBarLabel.accessibilityLabel)
}

@MainActor
@Test(arguments: [false, true])
func usageAgeSurvivesTimeoutAndRecoveryWithoutResizing(large: Bool) async throws {
    let suite = "UsageAge.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date(timeIntervalSince1970: 1_797_055_600)
    let window = UsageWindow(usedPercent: 61, durationMinutes: 10_080, resetsAt: now.addingTimeInterval(20_000))
    let snapshot = PaceSnapshot(weeklyWindow: window, fetchedAt: now)
    let model = PaceViewModel(snapshot: snapshot, now: now, pollingEnabled: false, defaults: defaults,
                              snapshotProvider: { throw CodexRateLimitClientError.responseTimedOut })
    func render(_ state: String) throws -> CGSize {
        let renderer = ImageRenderer(content: PaceMenuView(model: model, isLargeDisplay: .constant(large),
            initialComparison: .history, fixedHistory: WeeklyUsageHistory(readings: []))
            .environment(\.colorScheme, .dark).background(Color(white: 0.15)))
        renderer.scale = 2
        let image = try #require(renderer.nsImage)
        if let directory = ProcessInfo.processInfo.environment["CODEX_PACE_RESIZE_RENDER_DIRECTORY"] {
            let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            try bitmap.representation(using: .png, properties: [:])?.write(to:
                URL(fileURLWithPath: directory).appendingPathComponent("usage-\(state)-\(Int(image.size.width)).png"))
        }
        return image.size
    }
    model.updateClock(at: now.addingTimeInterval(43))
    #expect(UsageFreshness(snapshot: snapshot, model: model).age == "43s ago")
    #expect(UsageFreshness(snapshot: snapshot, model: model).headerAge == nil)
    let size = try render("fresh")
    model.updateClock(at: now.addingTimeInterval(60))
    #expect(UsageFreshness(snapshot: snapshot, model: model).headerAge == nil)
    model.updateClock(at: now.addingTimeInterval(61))
    #expect(UsageFreshness(snapshot: snapshot, model: model).headerAge == "61s ago")
    #expect(try render("delayed") == size)
    model.updateClock(at: now.addingTimeInterval(43))
    #expect(size.width == PaceMenuLayout.width * (large ? 2 : 1))
    await model.refresh()
    let failed = UsageFreshness(snapshot: snapshot, model: model)
    #expect(failed.stale && !failed.retrying)
    #expect(failed.help.contains("15 seconds"))
    #expect(failed.summary == "Updated 43s ago")
    model.updateClock(at: now.addingTimeInterval(720))
    let chart = WeeklyHistoryChart(history: nil, snapshot: snapshot, model: model, scale: 1)
    #expect(chart.outcome == "Updated 12m ago")
    #expect(chart.freshness.headerAge == "720s ago")
    #expect(try render("timeout") == size)
    let recovered = PaceSnapshot(weeklyWindow: window, fetchedAt: model.now)
    model.applyFreshSnapshot(recovered, now: model.now)
    let current = UsageFreshness(snapshot: recovered, model: model)
    #expect(!current.stale && current.age == "0s ago")
    #expect(current.headerAge == nil)
    #expect(!current.help.contains("15 seconds"))
    #expect(try render("recovered") == size)
}
