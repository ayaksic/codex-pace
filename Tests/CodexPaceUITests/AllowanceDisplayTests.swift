import AppKit
import CodexPaceCore
import SwiftUI
import Testing
@testable import CodexPaceUI

@Test @MainActor func standaloneCreditReadingsCenterUnderTheHub() throws {
    for current in [0.0, nil, 0.01234] {
        let value = current.map { $0.formatted(CreditGaugeChange.rateStyle($0)) } ?? "—"
        let minute = current == 0.01234
        let dial = CreditDial(label: minute ? "Credits last min" : "Credits/min",
                              window: minute ? "1m" : "15s", value: value,
                              change: nil, runway: nil, peak: "16.7",
                              current: current, maximum: 16.7,
                              color: PaceColors.usage, detail: "")
        let renderer = ImageRenderer(content: dial.frame(width: 110).environment(\.colorScheme, .dark))
        renderer.scale = 4
        let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        var hubX = Set<Int>()
        var valueX = Set<Int>()
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      color.alphaComponent > 0.5 else { continue }
                if y < 31 * 4 && color.blueComponent > color.redComponent + 0.4 {
                    hubX.insert(x)
                }
                if y >= 33 * 4 {
                    valueX.insert(x)
                }
            }
        }
        let hubCenter = Double(try #require(hubX.min()) + #require(hubX.max())) / 2
        let valueCenter = Double(try #require(valueX.min()) + #require(valueX.max())) / 2
        #expect(abs(hubCenter - valueCenter) <= 2, "Standalone \(value) must align with the blue hub.")
    }
}

@Test @MainActor func paceNeedleIsLinearAndPreservesBothStops() {
    let position = AllowanceGaugeRow.needlePosition(for:)
    #expect(position(0) == 0.5)
    for points in [-12.5, -5, -0.9, -0.4, 0.4, 5, 12.5] {
        let degreesFromCenter = (position(points) - 0.5) * 180
        #expect(abs(degreesFromCenter - points * 3.6) < 0.00001)
    }
    #expect(abs(position(0.9) + position(-0.9) - 1) < 0.00001)
    #expect(position(-5) < position(-0.9))
    #expect(position(-30) == 0)
    #expect(position(-25) == 0)
    #expect(position(25) == 1)
    #expect(position(30) == 1)
}

@Test @MainActor func gaugeWeekPreservesTrailingZerosWithAllowanceRemaining() throws {
    let suite = "AllowanceDisplayTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let week = UsageWindow(usedPercent: 1, durationMinutes: 10_080,
                           resetsAt: now.addingTimeInterval(604_800 * 0.999))
    let snapshot = PaceSnapshot(weeklyWindow: week, fetchedAt: now)
    let model = PaceViewModel(snapshot: snapshot, now: now, pollingEnabled: false, defaults: defaults)
    let row = AllowanceGaugeRow(snapshot: snapshot, model: model, scale: 1)
    #expect(row.summary.contains("99.9000% Week left"))
    #expect(row.summary.contains("0.9 percentage points below even pace. Slow down"))
    let renderer = ImageRenderer(content: row.frame(width: PaceMenuLayout.width - 26)
        .environment(\.colorScheme, .dark).background(Color(white: 0.15)))
    renderer.scale = 3
    let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
    #expect(bitmap.pixelsHigh == 71 * 3)
    if let path = ProcessInfo.processInfo.environment["PACE_GAUGE_PREVIEW"] {
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

@Test @MainActor func weekGaugeTicksWithoutRefreshingUsage() async throws {
    let suite = "AllowanceClock.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let week = UsageWindow(usedPercent: 1, durationMinutes: 10_080,
                           resetsAt: now.addingTimeInterval(604_800 * 0.999))
    let snapshot = PaceSnapshot(weeklyWindow: week, fetchedAt: now)
    let model = PaceViewModel(snapshot: snapshot, now: now, pollingEnabled: false, defaults: defaults)
    let row = AllowanceGaugeRow(snapshot: snapshot, model: model, scale: 1)
    let host = NSHostingView(rootView: row.frame(width: 440, height: 71))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 71),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = host
    func digits() async throws -> Data {
        try await Task.sleep(for: .milliseconds(60))
        host.layoutSubtreeIfNeeded()
        let rect = NSRect(x: 155, y: 34, width: 130, height: 20)
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: rect))
        host.cacheDisplay(in: rect, to: bitmap)
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
    let initial = try await digits()
    model.updateClock(at: now.addingTimeInterval(1))
    let next = try await digits()
    #expect(model.snapshot?.fetchedAt == now)
    #expect(row.summary.contains("99.8998% Week left"))
    #expect(initial != next)
}

@Test @MainActor func rollingWeekMovesBetweenTicksAndPausesOffscreen() async throws {
    _ = NSApplication.shared
    let week = UsageWindow(usedPercent: 1, durationMinutes: 10_080,
                           resetsAt: Date().addingTimeInterval(604_800 * 0.999))
    func content(frozen: Bool) -> some View {
        RollingWeekPercentage(value: "99.9000%", window: frozen ? nil : week, fontSize: 34)
            .frame(width: 280, height: 50)
    }
    let host = NSHostingView(rootView: content(frozen: false))
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 50),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.contentView = host
    panel.center()
    panel.level = .floating
    panel.orderFrontRegardless()
    defer { panel.orderOut(nil) }
    func frame() async throws -> Data {
        try await Task.sleep(for: .milliseconds(140))
        // cacheDisplay captures the model layer. Render the presentation layer
        // to include the compositor's in-flight digit positions.
        func findReel(_ view: NSView) -> ReelView? {
            if let reel = view as? ReelView { return reel }
            for child in view.subviews {
                if let reel = findReel(child) { return reel }
            }
            return nil
        }
        if let reel = findReel(host) {
            let layer = try #require(reel.layer?.presentation())
            let bitmap = try #require(reel.bitmapImageRepForCachingDisplay(in: reel.bounds))
            let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap)).cgContext
            context.clear(reel.bounds)
            layer.render(in: context)
            return try #require(bitmap.representation(using: .png, properties: [:]))
        }
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
    let first = try await frame()
    let second = try await frame()
    #expect((first != second) == !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    panel.orderOut(nil)
    let hidden = try await frame()
    let paused = try await frame()
    #expect(hidden == paused)
    panel.orderFrontRegardless()
    let resumed = try await frame()
    let moving = try await frame()
    #expect((resumed != moving) == !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    host.rootView = content(frozen: true)
    let reduced = try await frame()
    let still = try await frame()
    #expect(reduced == still)
}

@Test func countdownStripsBorrowAtTheSameInstant() throws {
    // The strip starts at zero and descends through 9 ... 1 back to zero.
    // Compare interpolated strip positions to the arithmetic odometer.
    for divisor in [1, 10, 100, 1_000, 10_000, 100_000, 1_000_000] {
        let points = ReelRun.offsets(divisor: divisor)
        let cycle = Double(divisor * 10)
        for units in [1_000_000.0, 999_999.75, 724_203.5, 100_000, 99_999.5, 10_000, 9_999.25, 9.75, 0.5, 0] {
            let phase = (cycle - units.truncatingRemainder(dividingBy: cycle)) / cycle
            let i = try #require(points.firstIndex { $0.time >= phase })
            let a = points[i - 1], b = points[i]
            let position = a.digit + (phase - a.time) / (b.time - a.time) * (b.digit - a.digit)
            let upper = Int(ceil(units))
            let borrow = upper % divisor == 0 ? Double(upper) - units : 0
            let expected = Double((10 - upper / divisor % 10) % 10) + borrow
            let error = abs(position - expected)
            #expect(min(error, abs(10 - error)) < 0.00001)
        }
    }
}

@Test @MainActor func reelStopsDuringQuietHoursAndResumesAtTheCorrectPhase() throws {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let hours = ActiveHours(start: start, deadline: start.addingTimeInterval(604_800))
    let quiet = try #require(hours.breaks.first { $0.start > start })
    let reading = RollingWeekPercentage(value: "", window: nil, fontSize: 13, activeHours: hours)
    let run = reading.run(at: quiet.start.addingTimeInterval(-5))
    #expect(run.stop == quiet.start)
    let paused = quiet.start.addingTimeInterval(10)
    #expect(abs(run.units(at: paused) - reading.units(at: paused)) < 0.00001)
    #expect(reading.run(at: paused).stop == paused)
    let resumed = reading.run(at: quiet.end)
    let later = quiet.end.addingTimeInterval(10)
    #expect(resumed.stop > later)
    #expect(abs(resumed.units(at: later) - reading.units(at: later)) < 0.00001)
}

@Test @MainActor func modelTicksKeepTheSameReelsButDeadlineChangesResync() throws {
    let view = ReelView(frame: NSRect(x: 0, y: 0, width: 280, height: 50))
    func configure(_ end: Date) throws -> CALayer {
        view.configure(ReelRun(zero: end, stop: end, secondsPerUnit: 0.6048), fontSize: 34, dark: true)
        view.layoutSubtreeIfNeeded()
        return try #require(view.layer?.sublayers?.first)
    }
    let end = Date().addingTimeInterval(438_000)
    let initial = try configure(end)
    let same = try configure(end)
    #expect(initial === same)
    let changed = try configure(end.addingTimeInterval(-60))
    #expect(initial !== changed)
}
