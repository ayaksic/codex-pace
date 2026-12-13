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
