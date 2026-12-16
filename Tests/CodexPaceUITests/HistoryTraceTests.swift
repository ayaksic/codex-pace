import SwiftUI
import Testing
@testable import CodexPaceUI

@Test func historyTracePreservesEndpointsAndBreaks() {
    var trace = HistoryTrace(scale: 1)
    let start = Date(timeIntervalSince1970: 0)
    for (x, y, seconds) in [(0, 0, 0), (1, 1, 1200), (2, 1, 1230), (3, 2, 1300),
                             (5, 3, 2501), (15, 3, 2600), (18, 4, 4000)] {
        trace.append(CGPoint(x: x, y: y), at: start.addingTimeInterval(Double(seconds)))
    }
    var expected = Path()
    expected.move(to: .zero)
    expected.addQuadCurve(to: CGPoint(x: 0.75, y: 0.5), control: .zero)
    expected.addQuadCurve(to: CGPoint(x: 2.25, y: 1.5), control: CGPoint(x: 1.5, y: 1))
    expected.addLine(to: CGPoint(x: 3, y: 2))
    expected.move(to: CGPoint(x: 5, y: 3))
    expected.addQuadCurve(to: CGPoint(x: 7, y: 3), control: CGPoint(x: 5, y: 3))
    expected.addLine(to: CGPoint(x: 13, y: 3))
    expected.addLine(to: CGPoint(x: 15, y: 3))
    expected.move(to: CGPoint(x: 18, y: 4))
    expected.addLine(to: CGPoint(x: 18, y: 4))
    #expect(trace.finish() == expected)
}

@Test func quietBandUsesEasternBoundsAndPlotCoordinates() throws {
    let start = try #require(UsagePatterns.eastern.date(from: DateComponents(year: 2026, month: 12, day: 16)))
    let chart = CGRect(x: 10, y: 5, width: 240, height: 80)
    func band(_ from: Double, _ to: Double) -> HistoryQuietBand {
        let interval = DateInterval(start: start.addingTimeInterval(from * 3600),
                                    end: start.addingTimeInterval(to * 3600))
        return HistoryQuietBand(interval, chart: chart, start: start, duration: 86400)
    }
    let morning = band(2, 8)
    #expect(morning.label == "2A-8A")
    #expect(morning.rect == CGRect(x: 30, y: 5, width: 60, height: 80))
    #expect(morning.rect.contains(CGPoint(x: 30, y: 40)))
    #expect(!morning.rect.contains(CGPoint(x: 90, y: 40)))
    #expect(!morning.rect.contains(CGPoint(x: 60, y: 4)))
    #expect(band(11.5, 12).label == "11:30A-12P")
    #expect(band(22.5, 24).label == "10:30P-12A")
    #expect(band(23, 30.5).label == "11P-6:30A")
}
