import AppKit
import CodexPaceCore
import SwiftUI
import Testing
@testable import CodexPaceUI

@Test func allowanceStepsUseOnlyActualReadingsFromTheCurrentWindow() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let reset = now.addingTimeInterval(86_400)
    let window = UsageWindow(usedPercent: 100, durationMinutes: 10_080, resetsAt: reset)
    let snapshot = PaceSnapshot(weeklyWindow: window, fetchedAt: now)

    func point(_ offset: TimeInterval, _ remaining: Double, resetOffset: TimeInterval = 0) -> WeeklyUsageReading {
        WeeklyUsageReading(date: now.addingTimeInterval(offset), remainingPercent: remaining,
                           resetsAt: reset.addingTimeInterval(resetOffset))
    }

    let first = point(-3_000, 56, resetOffset: 1)
    let recent = point(-900, 42)
    let series = AllowanceStepSeries(snapshot: snapshot, history: WeeklyUsageHistory(readings: [
        point(5, 11), point(-3_900, 90, resetOffset: -604_800), point(-605_000, 100),
        first, point(-1_800, 53), point(-1_800, 52), first,
        point(-900, 44), point(-700, 101), point(0, 21)
    ]), recent: [recent])

    #expect(series.readings == [first, recent, point(0, 0)])
    #expect(series.latest == point(0, 0))
    #expect(AllowanceStepSeries(snapshot: snapshot, history: nil, recent: []).readings == [point(0, 0)])
}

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

@Test @MainActor func paceNeedleShowsSmallGapsAndPreservesBothStops() {
    let position = AllowanceGaugeRow.needlePosition(for:)
    #expect(position(0) == 0.5)
    #expect((0.59...0.62).contains(position(-0.9)))
    #expect(abs(position(0.9) + position(-0.9) - 1) < 0.00001)
    #expect(position(-5) > position(-0.9))
    #expect(position(-25) == 1)
    #expect(position(30) == 0)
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
