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
