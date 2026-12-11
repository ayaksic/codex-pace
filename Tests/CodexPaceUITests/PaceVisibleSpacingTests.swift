import AppKit
import SwiftUI
import Testing
import CodexPaceCore
@testable import CodexPaceUI

@Test(arguments: [false, true]) @MainActor
func visibleSpacingMatchesTheRequestedPairsAndGroups(large: Bool) throws {
    let app = NSApplication.shared
    let previousAppearance = app.appearance
    app.appearance = NSAppearance(named: .darkAqua)
    defer { app.appearance = previousAppearance }
    let suite = "PaceVisibleSpacingTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date(timeIntervalSince1970: 1_787_181_600)
    let snapshot = PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: 26,
        durationMinutes: 10_080, resetsAt: now.addingTimeInterval(0.968 * 7 * 86_400)),
        fetchedAt: now, creditBalance: "62500.125",
        rateLimitResetCredits: RateLimitResetCredits(availableCount: 1, credits: [
            RateLimitResetCredit(id: "spacing-fixture", resetType: "codexRateLimits", status: "available",
                grantedAt: now, expiresAt: now.addingTimeInterval(12 * 86_400))
        ]))
    let earlier = PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: 16, durationMinutes: 10_080,
                                                         resetsAt: snapshot.weeklyWindow.resetsAt),
                               fetchedAt: now.addingTimeInterval(-3_600))
    let model = PaceViewModel(snapshot: earlier, now: now, pollingEnabled: false, defaults: defaults)
    model.applyFreshSnapshot(snapshot, now: now)
    model.setCreditExpirationNote(try #require(CreditExpirationNote("2026-12-31")))
    let renderer = ImageRenderer(content: PaceMenuView(model: model, isLargeDisplay: .constant(large))
        .environment(\.colorScheme, .dark)
        .background(Color(red: 0.15, green: 0.15, blue: 0.15)))
    renderer.scale = 2
    let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
    let scale: CGFloat = large ? 4 : 2
    func bands(_ test: (CGFloat, CGFloat, CGFloat) -> Bool) -> [ClosedRange<Int>] {
        var result: [ClosedRange<Int>] = []
        for y in 0..<bitmap.pixelsHigh {
            var count = 0
            for x in 0..<bitmap.pixelsWide {
                let color = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
                if test(color.redComponent * 255, color.greenComponent * 255, color.blueComponent * 255) {
                    count += 1
                }
            }
            if count >= 3 {
                if let last = result.last, last.upperBound + 1 == y {
                    result[result.count - 1] = last.lowerBound...y
                } else { result.append(y...y) }
            }
        }
        return result
    }
    let blue = bands { r,g,b in b-r > 25 && b > 75 }
    let purple = bands { r,g,b in r-g > 65 && b-g > 65 }
    let white = bands { r,g,b in min(r,g,b) > 150 && max(r,g,b)-min(r,g,b) < 20 }
    try #require(blue.count == 3)
    try #require(purple.count == 3)
    let header = try #require(white.first)
    let rows = white.filter { $0.lowerBound > purple[2].upperBound }
    try #require(rows.count == 5)
    func check(_ name: String, after: Int, before: Int, expected: CGFloat) {
        let pixels = CGFloat(before - after - 1)
        // One antialiased raster pixel at each visible edge may cross the threshold.
        #expect(abs(pixels - expected * scale) <= 2,
                "\(name): \(pixels / scale) pt, expected \(expected) pt")
    }
    check("top margin", after: -1, before: header.lowerBound, expected: PaceMenuLayout.groupGap)
    // Sample the panel fill inside its rounded corners, clear of the dial artwork.
    let sampleX = Int(25 * scale)
    func brightness(_ y: Int) -> CGFloat {
        bitmap.colorAt(x: sampleX, y: y)!.usingColorSpace(.deviceRGB)!.brightnessComponent
    }
    let background = brightness(0)
    let panel = ((header.upperBound + 1)..<blue[2].lowerBound).filter { brightness($0) > background + 0.01 }
    let top = try #require(panel.first)
    let bottom = try #require(panel.last)
    check("toolbar to gauges", after: header.upperBound, before: top,
          expected: PaceMenuLayout.groupGap)
    check("gauge panel height", after: top - 1, before: bottom + 1,
          expected: 3 + 29 + 2 + 20 + 2 + 12 + 3)
    // Sample both ends just above the needle axis at each display scale.
    let panelWidth = PaceMenuLayout.width - 2 * PaceMenuLayout.horizontalPadding
    for index in 0..<3 {
        let center = PaceMenuLayout.horizontalPadding + panelWidth * (CGFloat(index) + 0.5) / 3
        for side: CGFloat in [-1, 1] {
            let x = Int((center + side * 22) * scale)
            let y = top + Int(26 * scale)
            let color = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
            let green = index == 0 ? side > 0 : side < 0
            let difference = color.greenComponent - color.redComponent
            #expect(green ? difference > 0.2 : difference < -0.2)
        }
    }
    for color in [blue, purple] {
        #expect(color[0].lowerBound >= top)
        #expect(color[0].upperBound < top + Int(33 * scale))
        #expect(color[1].lowerBound >= top + Int(55 * scale))
        #expect(color[1].upperBound <= bottom)
    }
    #expect(white.contains { $0.lowerBound >= top + Int(34 * scale) && $0.upperBound < top + Int(54 * scale) })
    check("gauges to bars", after: bottom, before: blue[2].lowerBound,
          expected: PaceMenuLayout.groupGap)
    check("between bars", after: blue[2].upperBound, before: purple[2].lowerBound,
          expected: PaceMenuLayout.pairGap)
    check("bars to first row", after: purple[2].upperBound, before: rows[0].lowerBound,
          expected: PaceMenuLayout.groupGap)
    for index in 1..<rows.count {
        check("text rows \(index) and \(index + 1)", after: rows[index - 1].upperBound,
              before: rows[index].lowerBound, expected: PaceMenuLayout.groupGap)
    }
    check("bottom margin", after: rows.last!.upperBound, before: bitmap.pixelsHigh,
          expected: PaceMenuLayout.groupGap)

    // The date column must share both a dot axis and an even baseline grid,
    // including the credit-expiration button's label.
    let dotStart = Int((PaceMenuLayout.horizontalPadding + PaceMenuLayout.labelWidth
        + PaceMenuLayout.countdownWidth + 2 * PaceMenuLayout.columnGap
        + PaceMenuLayout.timestampDateWidth + PaceMenuLayout.timestampGap) * scale)
    let dotEnd = dotStart + Int(PaceMenuLayout.timestampSeparatorWidth * scale)
    var horizontalBounds: [ClosedRange<Int>] = []
    var verticalCenters: [CGFloat] = []
    for row in rows {
        var xs: [Int] = [], ys: [Int] = []
        for y in row {
            for x in dotStart..<dotEnd {
                let c = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
                if min(c.redComponent, c.greenComponent, c.blueComponent) > 0.6 {
                    xs.append(x); ys.append(y)
                }
            }
        }
        let minX = try #require(xs.min()), maxX = try #require(xs.max())
        let minY = try #require(ys.min()), maxY = try #require(ys.max())
        horizontalBounds.append(minX...maxX)
        verticalCenters.append(CGFloat(minY + maxY) / 2)
    }
    #expect(Set(horizontalBounds).count == 1, "All middle dots must have identical horizontal bounds")
    let pitch = (PaceMenuLayout.rowHeight + PaceMenuLayout.groupGap) * scale
    for index in 1..<verticalCenters.count {
        #expect(verticalCenters[index] - verticalCenters[index - 1] == pitch,
                "Every text row must use the same baseline spacing")
    }
}
