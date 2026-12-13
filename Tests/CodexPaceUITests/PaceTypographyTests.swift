import AppKit
import Testing
import SwiftUI
import CodexPaceCore
@testable import CodexPaceUI

@Test func primaryPercentagesUseSeravekOrTheSystemFallback() {
    let selected = PaceTypography.metricNativeFont(size: 34)
    if NSFont(name: "Seravek-Medium", size: 34) != nil {
        #expect(selected.familyName == "Seravek")
    }
    let fallback = PaceTypography.metricNativeFont(size: 34, name: "MissingPaceFontForTest")
    #expect(fallback == NSFont.systemFont(ofSize: 34, weight: .medium))
}

@Test func approvedColumnsFitTheNarrowWindowAndShareRowSpacing() {
    #expect(PaceMenuLayout.labelWidth + PaceMenuLayout.countdownWidth + PaceMenuLayout.dateWidth
        + 2 * PaceMenuLayout.columnGap + 2 * PaceMenuLayout.horizontalPadding == PaceMenuLayout.width)
    #expect(PaceMenuLayout.width == 466)
    #expect(PaceMenuLayout.pairGap == 4)
    #expect(PaceMenuLayout.groupGap == 11)
    #expect(PaceMenuLayout.countdownOffset == 14)
}

@Test @MainActor func countdownDayPrefixDoesNotMoveTheCommonClockBlock() throws {
    func size(_ days: Int) throws -> CGSize {
        let fields = DurationFields(days: days, hours: 8, minutes: 3, seconds: 1)
        return try #require(ImageRenderer(content: AlignedCountdown(fields: fields)).nsImage).size
    }
    #expect(try size(0) == size(13))
}

@Test @MainActor func countdownUnitCellsFitEveryRenderedSuffix() throws {
    for unit in ["d", "h", "m", "s"] {
        let text = Text(unit).font(PaceTypography.rowFont).monospacedDigit().fixedSize()
        let size = try #require(ImageRenderer(content: text).nsImage).size
        #expect(size.width <= PaceMenuLayout.durationUnitWidth,
                "The \(unit) suffix must fit without clipping")
    }
}

@Test @MainActor func countdownHidesLeadingZeroUnitsWithoutMovingColumns() throws {
    func render(_ fields: DurationFields) throws -> (CGSize, Int) {
        let renderer = ImageRenderer(content: AlignedCountdown(fields: fields)
            .foregroundStyle(.white).padding(20))
        renderer.scale = 2
        let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        var firstInk = bitmap.pixelsWide
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 {
                firstInk = min(firstInk, x)
            }
        }
        return (CGSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh), firstInk)
    }
    let hours = try render(DurationFields(hours: 1, minutes: 1, seconds: 36))
    let minutes = try render(DurationFields(hours: 0, minutes: 1, seconds: 36))
    let seconds = try render(DurationFields(hours: 0, minutes: 0, seconds: 36))
    let zero = try render(DurationFields(hours: 0, minutes: 0, seconds: 0))
    #expect(hours.0 == minutes.0 && minutes.0 == seconds.0 && seconds.0 == zero.0)
    let cellStride = Int(2 * (PaceMenuLayout.durationPartWidth + PaceMenuLayout.durationGap))
    #expect(minutes.1 - hours.1 >= cellStride - 2)
    #expect(seconds.1 - hours.1 >= 2 * cellStride - 20)
    #expect(zero.1 < Int(zero.0.width), "Zero duration must still display seconds")
}

@Test(arguments: [0.0, 0.5, 1.0]) @MainActor
func timelineDiamondCentersOnItsMarkIncludingEndpoints(fraction: Double) throws {
    let reset = Date(timeIntervalSince1970: 2_000_000_000)
    let window = UsageWindow(usedPercent: 0, durationMinutes: 10_080, resetsAt: reset)
    let progress = WeeklyTimelineProgress(window: window,
        at: reset.addingTimeInterval(-(1 - fraction) * 7 * 86_400))
    let view = NSHostingView(rootView: Button {} label: {
        WeeklyTimelineBar(progress: progress).frame(width: 200, height: 24)
    }.buttonStyle(.plain).padding(10).background(Color.gray)
        .environment(\.colorScheme, .light))
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 220, height: 44),
        styleMask: [.borderless], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.contentView = view
    panel.orderFront(nil)
    defer { panel.close() }
    view.layoutSubtreeIfNeeded()
    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let scale = Double(bitmap.pixelsWide) / 220
    var minX = bitmap.pixelsWide, maxX = -1
    for y in 0..<bitmap.pixelsHigh {
        for x in 0..<bitmap.pixelsWide {
            let color = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
            if color.redComponent < 0.05 && color.greenComponent < 0.05 && color.blueComponent < 0.05 {
                minX = min(minX, x); maxX = max(maxX, x)
            }
        }
    }
    #expect(Double(maxX - minX) >= 4 * scale, "The entire black diamond must remain visible")
    #expect(abs(Double(minX + maxX) / 2 - (10 + 200 * fraction) * scale) <= 1)
}

@Test @MainActor func opticalTextPreservesCompleteGlyphsWithoutFontLeading() throws {
    func inkSize<V: View>(_ view: V) throws -> CGSize {
        let renderer = ImageRenderer(content: view.foregroundStyle(.white).padding(20))
        renderer.scale = 2
        let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        var minX = bitmap.pixelsWide, minY = bitmap.pixelsHigh, maxX = -1, maxY = -1
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        return CGSize(width: maxX - minX + 1, height: maxY - minY + 1)
    }
    let samples: [(String, NSFont, CGFloat)] = [
        ("Stop until", PaceTypography.rowNativeFont, 0),
        ("Banked reset", PaceTypography.rowNativeFont, 0),
        ("67d 04h 00m 05s", PaceTypography.rowNativeFont, 0),
        ("Aug 25 · 1:31 PM", PaceTypography.rowNativeFont, 0),
        ("77%", PaceTypography.metricNativeFont(size: 34), 0.5),
        ("100.0%", PaceTypography.metricNativeFont(size: 34), 0.5),
    ]
    for (value, font, tracking) in samples {
        let plain = Text(value).font(Font(font)).tracking(tracking)
        let optical = PaceInkText(value: value, font: font, tracking: tracking)
        #expect(try inkSize(plain) == inkSize(optical))
        let plainHeight = try #require(ImageRenderer(content: plain).nsImage).size.height
        let opticalHeight = try #require(ImageRenderer(content: optical).nsImage).size.height
        #expect(opticalHeight < plainHeight)
    }
}

@Test @MainActor func emptyCountdownCellStillReservesItsColumn() throws {
    let row = PaceColumns { PaceInkText(value: "Credits") } middle: { EmptyView() }
        trailing: { PaceInkText(value: "Set expiration") }
    let size = try #require(ImageRenderer(content: row).nsImage).size
    let populated = PaceColumns { PaceInkText(value: "Credits") }
        middle: { AlignedCountdown(fields: DurationFields(days: 0, hours: 8, minutes: 3, seconds: 1)) }
        trailing: { PaceInkText(value: "Set expiration") }
    #expect(size.width == PaceMenuLayout.width - 2 * PaceMenuLayout.horizontalPadding)
    #expect(size == (try #require(ImageRenderer(content: populated).nsImage).size))
}

@Test func barSeparatorsUseEvenlySpacedPhysicalPixelCenters() {
    #expect(ComparisonBarGeometry.segmentCount == 50)
    for scale: CGFloat in [1, 2, 2.5, 4] {
        let ticks = ComparisonBarGeometry.ticks(width: 434, pixelScale: scale)
        #expect(ticks.count == 49)
        for position in ticks {
            let pixelPosition = position * scale
            #expect(abs(pixelPosition - floor(pixelPosition) - 0.5) < 0.0001)
        }
        let gaps = zip(ticks,ticks.dropFirst()).map { ($1 - $0) * scale }
        #expect((gaps.max()! - gaps.min()!) <= 1.0001)
    }
}

@Test func locallyBundledArealWeightsRegisterWithTheirActualFontNames() {
    // Public builds intentionally omit the licensed assets and use the fallback.
    // When supplied locally, verify that SwiftUI will receive the actual family.
    for weight in PaceTypography.Weight.allCases where PaceTypography.bundledURL(weight) != nil {
        _ = PaceTypography.font(size: 14, weight: weight)
        #expect(PaceTypography.isAvailable(weight))
        #expect(NSFont(name: "ABCAreal-\(weight.rawValue)", size: 14)?.familyName == "ABC Areal")
    }
}

@Test(arguments: [CGFloat(1), CGFloat(2)]) @MainActor
func rowGlyphsMatchNativeTextAtOnePixelPerPoint(scale: CGFloat) throws {
    let sample = "Banked reset"
    let columnWidth: CGFloat = 200
    // Share the origin modulo a whole column and the baseline, so the ink
    // can be compared directly without a golden image tied to one macOS font.
    let renderer = ImageRenderer(content: HStack(alignment: .firstTextBaseline, spacing: 0) {
        PaceInkText(value: sample)
            .environment(\.paceContentScale, scale)
            .frame(width: columnWidth, alignment: .leading)
        Text(sample).font(Font(NSFont.systemFont(ofSize: 14 * scale, weight: .medium)))
            .frame(width: columnWidth, alignment: .leading)
    }.foregroundStyle(.white).environment(\.displayScale, 1))
    renderer.scale = 1
    let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
    let width = Int(columnWidth)
    #expect(bitmap.pixelsWide == width * 2)
    var optical: [CGFloat] = [], native: [CGFloat] = []
    for y in 0..<bitmap.pixelsHigh {
        for x in 0..<width {
            optical.append(try #require(bitmap.colorAt(x: x, y: y)).alphaComponent)
            native.append(try #require(bitmap.colorAt(x: x + width, y: y)).alphaComponent)
        }
    }
    #expect(native.contains { $0 > 0.9 })
    #expect(optical.elementsEqual(native))
}

@Test @MainActor func countdownRowsShowSecondsOnlyInTheLastHour() {
    func row(_ days: Int, _ hours: Int, _ minutes: Int, _ seconds: Int) -> DurationDisplay {
        AlignedCountdown(fields: DurationFields(days: days, hours: hours, minutes: minutes, seconds: seconds)).display
    }
    #expect(row(1, 0, 0, 30).compactText == "1d 0h 0m")
    #expect(row(0, 1, 0, 0).compactText == "1h 0m")
    #expect(!row(0, 1, 0, 0).accessibilityLabel.contains("seconds"))
    #expect(row(0, 0, 59, 59).compactText == "59m 59s")
    #expect(row(0, 0, 0, 1).compactText == "1s")
    #expect(row(0, 0, 0, 0).compactText == "0s")
}
