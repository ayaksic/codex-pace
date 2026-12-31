import AppKit
import SwiftUI
import Testing
import CodexPaceCore
@testable import CodexPaceUI

@Test func runoutRowMovesFirstOnlyWhenItsDateIsEarlier() {
    let earlier = Date(timeIntervalSince1970: 1_000)
    let later = earlier.addingTimeInterval(60)
    #expect(runoutPrecedesStoppage(runout: earlier, stoppage: later))
    #expect(!runoutPrecedesStoppage(runout: later, stoppage: earlier))
    #expect(!runoutPrecedesStoppage(runout: earlier, stoppage: earlier))
    #expect(!runoutPrecedesStoppage(runout: nil, stoppage: later))
    #expect(!runoutPrecedesStoppage(runout: earlier, stoppage: nil))
}

@Test @MainActor func bankedResetRowsAreAlwaysVisibleAndRespectScreenLimit() throws {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let suiteName = "PaceMenuLayoutTests.\(UUID())"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let model = PaceViewModel(
        snapshot: PaceSnapshot(
            weeklyWindow: UsageWindow(usedPercent: 100, durationMinutes: 10_080,
                                     resetsAt: now.addingTimeInterval(3_600)),
            fetchedAt: now,
            rateLimitResetCredits: RateLimitResetCredits(availableCount: 2, credits: (0..<2).map {
                RateLimitResetCredit(id: "fixture-\($0)", resetType: "codexRateLimits",
                                     status: "available", grantedAt: now,
                                     expiresAt: now.addingTimeInterval(Double($0 + 1) * 86_400),
                                     title: "Rate-limit reset")
            })
        ), now: now, pollingEnabled: false, defaults: defaults
    )
    let withResets = try #require(model.snapshot)
    for large in [false, true] {
        func size(height: CGFloat?, maximumHeight: CGFloat = .infinity) throws -> CGSize {
            let renderer = ImageRenderer(content: PaceMenuView(
                model: model, isLargeDisplay: .constant(large),
                maximumHeight: maximumHeight
            ))
            renderer.proposedSize = ProposedViewSize(width: nil, height: height)
            return try #require(renderer.nsImage).size
        }
        model.applyFreshSnapshot(PaceSnapshot(weeklyWindow: withResets.weeklyWindow, fetchedAt: now), now: now)
        let collapsed = try size(height: nil)
        model.applyFreshSnapshot(withResets, now: now)
        let expanded = try size(height: nil)
        let constrained = try size(height: 0)
        #expect(expanded.height > collapsed.height)
        #expect(constrained == expanded)
        let bounded = try size(height: nil, maximumHeight: collapsed.height)
        #expect(bounded.height == collapsed.height)
        #expect(bounded.width == expanded.width)
    }
}

@Test(arguments: [false, true]) @MainActor
func nativeHostedContentResizesWhenResetRowsArrive(menuPanel: Bool) throws {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let suiteName = "PaceMenuLayoutTests.\(UUID())"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let model = PaceViewModel(
        snapshot: PaceSnapshot(
            weeklyWindow: UsageWindow(usedPercent: 100, durationMinutes: 10_080,
                                     resetsAt: now.addingTimeInterval(3_600)),
            fetchedAt: now,
            creditBalance: "62500",
            rateLimitResetCredits: RateLimitResetCredits(availableCount: 2, credits: (0..<2).map {
                RateLimitResetCredit(id: "fixture-\($0)", resetType: "codexRateLimits",
                                     status: "available", grantedAt: now,
                                     expiresAt: now.addingTimeInterval(Double($0 + 1) * 86_400),
                                     title: "Rate-limit reset")
            })
        ), now: now, pollingEnabled: false, defaults: defaults
    )

    model.setCreditExpirationNote(try #require(CreditExpirationNote("2026-12-31")))
    let expandedSnapshot = try #require(model.snapshot)
    model.applyFreshSnapshot(PaceSnapshot(weeklyWindow: expandedSnapshot.weeklyWindow, fetchedAt: now), now: now)
    let sizer = PaceWindowSizer()
    let initialFrame = CGRect(x: 100, y: 100, width: 412, height: 240)
    let window: NSWindow = menuPanel
        ? NSPanel(contentRect: initialFrame, styleMask: [.borderless, .nonactivatingPanel],
                  backing: .buffered, defer: false)
        : NSWindow(contentRect: initialFrame, styleMask: [.titled, .resizable],
                   backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    var measurements: [CGSize] = []
    let content = PaceMenuView(model: model, isLargeDisplay: menuPanel ? nil : .constant(false),
                              maximumHeight: 700)
        .background(Color(nsColor: .windowBackgroundColor))
        .onPreferenceChange(PaceContentSizeKey.self) { size in
            measurements.append(size)
            DispatchQueue.main.async { sizer.updateContentSize(size) }
        }
    window.contentView = NSHostingView(rootView: content)
    sizer.window = window
    func settle() {
        for _ in 0..<60 {
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }
    settle()
    let collapsedHeight = window.contentLayoutRect.height
    let measurementsBefore = measurements.count
    withAnimation { model.applyFreshSnapshot(expandedSnapshot, now: now) }
    settle()
    if menuPanel, let outputPath = ProcessInfo.processInfo.environment["CODEX_PACE_PANEL_RENDER_PATH"],
       let view = window.contentView,
       let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: outputPath))
    }
    #expect(measurements.count > measurementsBefore)
    #expect(window.contentLayoutRect.height > collapsedHeight + 30)
    #expect(abs(window.contentLayoutRect.height - (measurements.last?.height ?? 0)) < 1)
    withAnimation {
        model.applyFreshSnapshot(PaceSnapshot(weeklyWindow: expandedSnapshot.weeklyWindow, fetchedAt: now), now: now)
    }
    settle()
    #expect(abs(window.contentLayoutRect.height - collapsedHeight) < 1)
    #expect(abs(window.contentLayoutRect.height - (measurements.last?.height ?? 0)) < 1)
}

@Test func emptySiblingPreferenceDoesNotEraseMeasuredContentSize() {
    var size = CGSize(width: 412, height: 313)
    PaceContentSizeKey.reduce(value: &size, nextValue: { .zero })
    #expect(size == CGSize(width: 412, height: 313))
    PaceContentSizeKey.reduce(value: &size, nextValue: { CGSize(width: 412, height: 233) })
    #expect(size == CGSize(width: 412, height: 233))
}

@Test @MainActor func creditNoteLayoutsScaleAndStayBounded() throws {
    let suite = "CreditLayoutTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date(timeIntervalSince1970: 1_787_181_600)
    let model = PaceViewModel(snapshot: PaceSnapshot(
        weeklyWindow: UsageWindow(usedPercent: 20, durationMinutes: 10_080,
                                 resetsAt: now.addingTimeInterval(86_400)),
        fetchedAt: now, creditBalance: "62500.125"), now: now, pollingEnabled: false, defaults: defaults)
    func size(_ large: Bool, bounded: Bool = false) throws -> CGSize {
        try #require(ImageRenderer(content: PaceMenuView(model: model,
            isLargeDisplay: .constant(large), maximumHeight: bounded ? 100 : .infinity)).nsImage).size
    }
    let withoutNote = try size(false)
    model.setCreditExpirationNote(try #require(CreditExpirationNote("2026-12-31")))
    let single = try size(false)
    let double = try size(true)
    #expect(single.height == withoutNote.height) // Expiration stays on the existing credit row.
    #expect(single.width == PaceMenuLayout.width)
    #expect(double.width == single.width * 2)
    #expect(abs(double.height - single.height * 2) < 1)
    #expect(try size(true, bounded: true).height == 100)
    model.removeCreditExpirationNote()
    #expect(try size(false) == withoutNote)
    let editor = try #require(ImageRenderer(content: CreditExpirationEditor(model: model)).nsImage)
    #expect(editor.size.width == 380)
}

@Test @MainActor func mainWindowScalesToArbitraryWidthsAndScrollsAtChosenHeight() async throws {
    let suite = "ResizablePaceWindowTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let weeklyWindow = UsageWindow(usedPercent: 99, durationMinutes: 10_080,
                                  resetsAt: now.addingTimeInterval(6 * 86_400))
    let model = PaceViewModel(snapshot: PaceSnapshot(weeklyWindow: weeklyWindow, fetchedAt: now),
                              now: now, pollingEnabled: false, defaults: defaults)
    let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 620, height: 600),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    var measuredSize = CGSize.zero
    window.contentView = NSHostingView(rootView: PaceMainWindowView(model: model)
        .background(Color(nsColor: .windowBackgroundColor))
        .onPreferenceChange(PaceContentSizeKey.self) { measuredSize = $0 })
    func settle() async throws {
        for _ in 0..<30 {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
    try await settle()
    #expect(window.frame.width == PaceMenuLayout.width * 2)
    let heightWithoutCredits = window.contentLayoutRect.height
    model.applyFreshSnapshot(PaceSnapshot(weeklyWindow: weeklyWindow, fetchedAt: now,
        creditBalance: "62500.125"), now: now)
    try await settle()
    #expect(window.contentLayoutRect.height > heightWithoutCredits)
    // Keep the balance constant while measuring the effect of banked resets.
    let initialHeight = window.contentLayoutRect.height
    model.applyFreshSnapshot(PaceSnapshot(weeklyWindow: weeklyWindow, fetchedAt: now,
        creditBalance: "62500.125", rateLimitResetCredits: RateLimitResetCredits(
            availableCount: 1, credits: [RateLimitResetCredit(id: "fixture", resetType: "codexRateLimits",
                status: "available", grantedAt: now, expiresAt: now.addingTimeInterval(5 * 86_400))])), now: now)
    model.setCreditExpirationNote(try #require(CreditExpirationNote("2026-12-31")))
    try await settle()
    // Expiry pacing hides Reset at and Stop until, so this reading shrinks.
    #expect(window.contentLayoutRect.height < initialHeight)
    #expect(abs(window.contentLayoutRect.height - measuredSize.height) < 1)
    // Additional later resets must still grow the fitted window.
    model.applyFreshSnapshot(PaceSnapshot(weeklyWindow: weeklyWindow, fetchedAt: now,
        creditBalance: "62500.125", rateLimitResetCredits: RateLimitResetCredits(
            availableCount: 3, credits: [5, 10, 11].map { days in
                RateLimitResetCredit(id: "fixture-\(days)", resetType: "codexRateLimits",
                    status: "available", grantedAt: now, expiresAt: now.addingTimeInterval(Double(days) * 86_400))
            })), now: now)
    try await settle()
    #expect(window.contentLayoutRect.height > initialHeight)
    #expect(abs(window.contentLayoutRect.height - measuredSize.height) < 1)

    for size in [CGSize(width: 480, height: 360), CGSize(width: 850, height: 650),
                 CGSize(width: 1050, height: 360)] {
        window.setContentSize(size)
        try await settle()
        #expect(window.contentLayoutRect.size == size)
        #expect(abs(measuredSize.width - size.width) < 1)
        #expect(measuredSize.height <= size.height)
        let scrollView = findScrollView(in: try #require(window.contentView))
        let scroll = try #require(scrollView)
        #expect(scroll.hasVerticalScroller)
        if size.width == 1050 {
            let document = try #require(scroll.documentView)
            #expect(document.frame.height > scroll.contentSize.height)
            scroll.contentView.scroll(to: CGPoint(x: 0, y: document.frame.height - scroll.contentSize.height))
            scroll.reflectScrolledClipView(scroll.contentView)
            #expect(scroll.contentView.bounds.minY > 0)
            #expect(scroll.contentView.bounds.maxY <= document.frame.height + 1)
        }
        if let directory = ProcessInfo.processInfo.environment["CODEX_PACE_RESIZE_RENDER_DIRECTORY"],
           let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to:
                URL(fileURLWithPath: directory).appendingPathComponent("resize-\(Int(size.width)).png"))
        }
    }
    // Later updates must respect manual sizing, even at the old compact width.
    for width in [PaceMenuLayout.width * 2, PaceMenuLayout.width] {
        window.setContentSize(CGSize(width: width, height: 360))
        try await settle()
        model.objectWillChange.send()
        try await settle()
        #expect(window.contentLayoutRect.size == CGSize(width: width, height: 360))
        #expect(abs(measuredSize.width - width) < 1)
    }
}

@MainActor private func findScrollView(in view: NSView) -> NSScrollView? {
    if let scroll = view as? NSScrollView { return scroll }
    return view.subviews.lazy.compactMap { findScrollView(in: $0) }.first
}

@Test @MainActor func creditConsumptionSpacingFillsTheWindowAndContractsBeforeScrolling() async throws {
    let suite = "PaceCreditWindowTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date(timeIntervalSince1970: 1_796_844_000)
    let week = UsageWindow(usedPercent: 100, durationMinutes: 10_080,
                           resetsAt: now.addingTimeInterval(3 * 86_400))
    let bankedReset = RateLimitResetCredit(id: "layout-fixture", resetType: "codexRateLimits",
        status: "available", grantedAt: now, expiresAt: now.addingTimeInterval(17 * 86_400))
    func reading(at date: Date, balance: Int) -> PaceSnapshot {
        PaceSnapshot(weeklyWindow: week, fetchedAt: date, creditBalance: String(balance),
            rateLimitResetCredits: RateLimitResetCredits(availableCount: 1, credits: [bankedReset]),
            ordinaryUsageAllowed: false, accountID: "layout-fixture")
    }
    let model = PaceViewModel(snapshot: reading(at: now.addingTimeInterval(-600), balance: 25_000),
        now: now.addingTimeInterval(-600), pollingEnabled: false, defaults: defaults,
        creditConsumptionAlert: {}, usageResetAlert: {}, bankedResetWarning: { _, _ in })
    var balance = 25_000
    for slot in 1...40 {
        balance -= (slot * slot + 3 * slot + 5) % 11
        let date = now.addingTimeInterval(Double(slot * 15 - 600))
        model.applyFreshSnapshot(reading(at: date, balance: balance), now: date)
    }
    model.saveAPICredit(balance: 100, expiration: CreditExpirationNote("2026-12-18"), confirmBalance: true)
    model.setCreditExpirationNote(try #require(CreditExpirationNote("2026-12-31")))
    try #require(model.currentCreditGauges != nil)
    try #require(model.visibleResetCountdownTargets.count == 1)
    try #require(model.visibleExpirationRows.count == 3)

    let referenceSize = CGSize(width: PaceMenuLayout.width * 2, height: 524)
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: referenceSize.width, height: 550),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    defer { window.close() }
    let host = NSHostingView(rootView: PaceMainWindowView(model: model)
        .environment(\.colorScheme, .dark)
        .background(Color(nsColor: .windowBackgroundColor)))
    window.contentView = host
    func settle() async throws {
        for _ in 0..<30 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
    try await settle()
    #expect(abs(window.contentLayoutRect.height - referenceSize.height) <= 1)

    func render(height: CGFloat) async throws -> NSBitmapImageRep {
        let size = CGSize(width: referenceSize.width, height: height)
        window.setContentSize(size)
        try await settle()
        #expect(window.contentLayoutRect.size == size)
        let scroll = try #require(findScrollView(in: host))
        let document = try #require(scroll.documentView)
        #expect(abs(document.frame.height - scroll.contentSize.height) <= 0.5)
        #expect(scroll.verticalScroller?.isEnabled != true)
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return bitmap
    }

    func timestampDotCenters(_ bitmap: NSBitmapImageRep) throws -> [CGFloat] {
        let scale = CGFloat(bitmap.pixelsWide) / PaceMenuLayout.width
        let dotStart = Int((PaceMenuLayout.horizontalPadding + PaceMenuLayout.labelWidth
            + PaceMenuLayout.countdownWidth + 2 * PaceMenuLayout.columnGap
            + PaceMenuLayout.timestampDateWidth + PaceMenuLayout.timestampGap) * scale)
        let dotEnd = dotStart + Int(PaceMenuLayout.timestampSeparatorWidth * scale)
        var bands: [ClosedRange<Int>] = []
        for y in bitmap.pixelsHigh / 2..<bitmap.pixelsHigh {
            let hasInk = (dotStart..<dotEnd).contains { x in
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                return min(color.redComponent, color.greenComponent, color.blueComponent) > 0.6
            }
            if hasInk {
                if let last = bands.last, last.upperBound + 1 == y {
                    bands[bands.count - 1] = last.lowerBound...y
                } else {
                    bands.append(y...y)
                }
            }
        }
        try #require(bands.count == 4)
        return bands.map { CGFloat($0.lowerBound + $0.upperBound) / scale }
    }

    let reference = try await render(height: referenceSize.height)
    let shorter = try await render(height: 500)
    let fullRows = try timestampDotCenters(reference)
    let shortRows = try timestampDotCenters(shorter)
    let fullPitches = zip(fullRows.dropFirst(), fullRows).map(-)
    let shortPitches = zip(shortRows.dropFirst(), shortRows).map(-)
    #expect(fullPitches.allSatisfy { abs($0 - fullPitches[0]) <= 0.5 })
    #expect(shortPitches.allSatisfy { abs($0 - shortPitches[0]) <= 0.5 })
    #expect(fullPitches[0] > shortPitches[0])
    #expect(fullRows[0] > shortRows[0])
    #expect(abs((fullRows[3] - shortRows[3]) - 24) <= 0.5)

    if let directory = ProcessInfo.processInfo.environment["CODEX_PACE_RESIZE_RENDER_DIRECTORY"] {
        try reference.representation(using: .png, properties: [:])?.write(to:
            URL(fileURLWithPath: directory).appendingPathComponent("credit-consumption-fit-524.png"))
    }

    window.setContentSize(CGSize(width: referenceSize.width, height: 440))
    try await settle()
    let scroll = try #require(findScrollView(in: host))
    let document = try #require(scroll.documentView)
    #expect(document.frame.height > scroll.contentSize.height)
    #expect(scroll.verticalScroller?.isEnabled == true)

    #expect(model.allowanceTimeRemainingPercentageText(for: week) == "42.8571%")
}

@Test(arguments: [false, true]) @MainActor
func firstReadingFitsStartupWindowOnceUnlessUserAlreadyResized(manualResize: Bool) async throws {
    let suite = "PaceStartupSizingTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let model = PaceViewModel(now: now, pollingEnabled: false, defaults: defaults)
    let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 466, height: PaceMenuLayout.minimumWindowHeight),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.contentView = NSHostingView(rootView: PaceMainWindowView(model: model))
    func settle() async throws {
        for _ in 0..<30 {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
    try await settle()
    if manualResize { window.setContentSize(CGSize(width: 560, height: 300)); try await settle() }
    let initialSize = window.contentLayoutRect.size
    let snapshot = PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: 100, durationMinutes: 10_080,
        resetsAt: now.addingTimeInterval(86_400)), fetchedAt: now, creditBalance: "62500",
        rateLimitResetCredits: RateLimitResetCredits(availableCount: 2, credits: (0..<2).map {
            RateLimitResetCredit(id: "startup-fixture-\($0)", resetType: "codexRateLimits", status: "available",
                grantedAt: now, expiresAt: now.addingTimeInterval(Double($0 + 2) * 86_400))
        }))
    model.applyFreshSnapshot(snapshot, now: now)
    try await settle()
    if manualResize { #expect(window.contentLayoutRect.size == initialSize) }
    else {
        #expect(window.frame.width == PaceMenuLayout.width * 2)
        #expect(window.contentLayoutRect.height > initialSize.height)
        let host = try #require(window.contentView)
        let scroll = try #require(findScrollView(in: host))
        let document = try #require(scroll.documentView)
        #expect(document.frame.height <= scroll.contentSize.height + 1)
    }
    let fittedSize = window.contentLayoutRect.size
    model.applyFreshSnapshot(PaceSnapshot(weeklyWindow: snapshot.weeklyWindow, fetchedAt: now), now: now)
    try await settle()
    #expect(window.contentLayoutRect.width == fittedSize.width)
    #expect(window.contentLayoutRect.height < fittedSize.height)
}

@Test @MainActor func estimateVisibilityResizesTheRenderedWindowAtEveryScale() async throws {
    let suite = "PaceDynamicRowsTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let model = PaceViewModel(snapshot: PaceSnapshot(weeklyWindow: UsageWindow(
        usedPercent: 0, durationMinutes: 10_080, resetsAt: now.addingTimeInterval(6 * 86_400)),
        fetchedAt: now, creditBalance: "0"), now: now, pollingEnabled: false, defaults: defaults,
        creditConsumptionAlert: {}, usageResetAlert: {}, bankedResetWarning: { _, _ in })
    let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 466, height: 380),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.contentView = NSHostingView(rootView: PaceMainWindowView(model: model).environment(\.colorScheme, .dark)
        .background(Color(nsColor: .windowBackgroundColor)))
    func settle() async throws {
        for _ in 0..<30 {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
    func capture(_ name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["CODEX_PACE_RESIZE_RENDER_DIRECTORY"],
              let view = window.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to:
            URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }
    try await settle()
    #expect(window.frame.width == PaceMenuLayout.width * 2)
    let baseHeight = window.contentLayoutRect.height / 2
    for width: CGFloat in [466, 700, 932] {
        let scale = width / PaceMenuLayout.width
        window.setContentSize(CGSize(width: width, height: ceil(baseHeight * scale)))
        try await settle()
        let expandedHeight = window.contentLayoutRect.height
        try capture("rows-expanded-\(Int(width))")
        model.setManualResetAt(now.addingTimeInterval(3_600))
        try await settle()
        #expect(window.frame.width == width)
        // Hiding Time ahead removes exactly one row and its shared peer gap.
        let pitch = (PaceMenuLayout.rowHeight + PaceMenuLayout.groupGap) * scale
        #expect(abs(expandedHeight - window.contentLayoutRect.height - pitch) < 1)
        #expect(window.contentAspectRatio == window.contentRect(forFrameRect: window.frame).size)
        try capture("rows-estimate-\(Int(width))")
        let compactFrame = window.frame
        for _ in 0..<3 {
            model.objectWillChange.send()
            try await settle()
            #expect(window.frame == compactFrame)
        }
        let host = try #require(window.contentView)
        let scroll = try #require(findScrollView(in: host))
        let document = try #require(scroll.documentView)
        #expect(document.frame.height <= scroll.contentSize.height + 1)
        model.clearManualReset()
        try await settle()
        #expect(window.frame.width == width)
        #expect(abs(window.contentLayoutRect.height - expandedHeight) < 1)
    }
}

@Test func timelineLayoutsAndHistoryRoundTrip() {
    let layouts = PaceComparisonMode.timelineOptions(spending: false)
    #expect(layouts.map(\.title) == ["One bar", "Two bars", "Dates"])
    #expect(PaceComparisonMode.timelineOptions(spending: true) == layouts + [.creditConsumption])
    var navigation = PaceNavigation(initial: .history, spending: false)
    #expect(navigation.title == "History")
    navigation.toggle()
    #expect(navigation.current == .timeline)
    for layout in layouts {
        navigation.select(layout)
        #expect(navigation.title == "Timeline")
        navigation.toggle()
        #expect(navigation.current == .history)
        navigation.toggle()
        #expect(navigation.current == layout)
    }
}

@Test func creditTransitionsKeepTimelineReachable() {
    var navigation = PaceNavigation(initial: .upcomingDates, spending: false)
    navigation.spendingChanged(true)
    #expect(navigation.current == .creditConsumption)
    navigation.spendingChanged(false)
    #expect(navigation.current == .history)
    navigation.spendingChanged(true)
    #expect(navigation.current == .creditConsumption)
    navigation.toggle()
    #expect(navigation.current == .history)
    navigation.toggle()
    #expect(navigation.current == .creditConsumption)
    navigation.select(.creditConsumption)
    navigation.toggle()
    navigation.spendingChanged(false)
    navigation.toggle()
    #expect(navigation.current == .timeline)
}

@Test @MainActor func historyLabelsTheFirstMiddleAndLastMidnightTicks() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
    func date(_ month: Int, _ day: Int, hour: Int = 0) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour)))
    }

    let ticks = WeeklyHistoryChart.dayTicks(from: try date(11, 24, hour: 19),
                                           through: try date(12, 1, hour: 19), calendar: calendar)
    let expectedTicks = try (25...30).map { try date(11, $0) } + [date(12, 1)]
    let expectedLabels = try [date(11, 25), date(11, 28), date(12, 1)]
    #expect(ticks.map(\.date) == expectedTicks)
    #expect(ticks.filter(\.isLabeled).map(\.date) == expectedLabels)
}

@Test @MainActor func historyPacesTheAllowanceToThePlannedStopWhileHeaderUsesSevenDays() throws {
    let hour: TimeInterval = 3_600
    let start = Date(timeIntervalSince1970: 2_000_000_000)
    let window = UsageWindow(usedPercent: 51, durationMinutes: 10_080, resetsAt: start.addingTimeInterval(168 * hour))
    let estimate = start.addingTimeInterval(98 * hour)
    let stop = estimate.addingTimeInterval(-2 * hour)
    let now = stop.addingTimeInterval(-(2 * hour + 19 * 60 + 15))
    let snapshot = PaceSnapshot(weeklyWindow: window, fetchedAt: now.addingTimeInterval(-5 * 60))
    let suite = "HistoryPace.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = PaceViewModel(snapshot: snapshot, now: now, pollingEnabled: false, defaults: defaults)
    #expect(model.plannedStoppingTime == window.resetsAt)
    model.setManualResetAt(estimate)
    #expect(model.plannedStoppingTime == estimate)
    model.setPlannedIdleHours(2)
    let stoppingTime = try #require(model.plannedStoppingTime)
    #expect(stoppingTime == stop)
    let chart = WeeklyHistoryChart(history: nil, snapshot: snapshot, model: model, scale: 1)
    #expect(chart.idlePeriod == DateInterval(start: stop, end: estimate))
    #expect(chart.axisTitle("Est. reset", at: estimate) == "Est. reset")
    #expect(chart.reset == ResetCountdownTarget(date: estimate, kind: .manualEstimate))
    #expect(chart.evenPacePercent(at: start) == 100)
    #expect(chart.evenPacePercent(at: start.addingTimeInterval(48 * hour)) == 50)
    #expect(chart.evenPacePercent(at: stop) == 0)
    #expect(chart.evenPacePercent(at: estimate) == 0)
    #expect(chart.accessibilitySummary.contains("Even pace: 2.4%."))
    #expect(model.timeRemainingPercentageText == "1.4%")

    let duringIdle = PaceViewModel(snapshot: snapshot, now: stop.addingTimeInterval(hour),
                                  pollingEnabled: false, defaults: defaults)
    #expect(duringIdle.plannedStoppingTime == stop)
    #expect(duringIdle.activeTimeRemainingSeconds == 0)
}

@Test func historyAndUpcomingDatesOmitTheTwoProjectionRows() {
    #expect(PaceComparisonMode.bars.showsProjectionRows)
    #expect(PaceComparisonMode.timeline.showsProjectionRows)
    #expect(!PaceComparisonMode.history.showsProjectionRows)
    #expect(!PaceComparisonMode.upcomingDates.showsProjectionRows)
    #expect(!PaceComparisonMode.creditConsumption.showsProjectionRows)
}

@Test func historyRoundsOnlyTheRecentLegend() {
    for (rate, legend) in [(0.0, "0%"), (0.003, "<1%"), (0.9999, "<1%"), (1, "1%"), (4.01114, "4%"), (4.8, "5%")] {
        let rates = PaceHourlyRates(recentPerHour: rate, remainingPerHour: 0.136)
        #expect(rates.recentLegendPercent == legend)
        #expect(rates.remainingPercent == "0.136%")
    }
    #expect(PaceHourlyRates(recentPerHour: 4.01114, remainingPerHour: 0.136).recentPercent == "4.01%")
}

@Test func historyProjectionHoverIncludesPathsMarkersAndSharedOrigin() {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let runout = HistoryProjection(kind: .runout, date: now.addingTimeInterval(4 * 3_600))
    let stop = HistoryProjection(kind: .stop, date: now.addingTimeInterval(4 * 86_400))
    let origin = CGPoint(x: 30, y: 50)
    let tracks = [HistoryProjectionTrack(projection: runout, origin: origin, endpoint: CGPoint(x: 45, y: 70)),
                  HistoryProjectionTrack(projection: stop, origin: origin, endpoint: CGPoint(x: 200, y: 35))]
    func hit(_ x: CGFloat, _ y: CGFloat) -> [HistoryProjection] {
        HistoryProjectionTrack.hovered(at: CGPoint(x: x, y: y), tracks: tracks, scale: 1)
    }
    #expect(hit(30, 50) == [runout, stop])
    #expect(hit(40, 60) == [runout])
    #expect(hit(45, 72) == [runout])
    #expect(hit(110, 48) == [stop])
    #expect(hit(202, 42) == [stop])
    #expect(hit(202, 35) == [stop])
    #expect(hit(110, 30).isEmpty)
}

@Test @MainActor func historyFillsWindowBesideThreeCountdownRows() throws {
    let suite = "HistoryFit.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date(timeIntervalSince1970: 1_797_055_600)
    let reset = now.addingTimeInterval(167 * 3600)
    let banked = RateLimitResetCredit(id: "fixture", resetType: "codexRateLimits", status: "available",
                                      grantedAt: now, expiresAt: now.addingTimeInterval(14 * 86_400))
    func reading(_ used: Double, at date: Date) -> PaceSnapshot {
        PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: used, durationMinutes: 10_080, resetsAt: reset),
                     fetchedAt: date, creditBalance: "12000",
                     rateLimitResetCredits: RateLimitResetCredits(availableCount: 1, credits: [banked]))
    }
    let model = PaceViewModel(snapshot: reading(0, at: now.addingTimeInterval(-3500)),
                              now: now, pollingEnabled: false, defaults: defaults)
    model.applyFreshSnapshot(reading(3, at: now), now: now)
    model.setCreditExpirationNote(try #require(CreditExpirationNote("2026-12-31")))
    try #require(model.projectedRunoutAt != nil)
    try #require(model.visibleExpirationRows.count + model.visibleResetCountdownTargets.count == 3)
    let history = WeeklyUsageHistory(readings: [
        WeeklyUsageReading(date: now.addingTimeInterval(-604800), remainingPercent: 100,
                           resetsAt: reset.addingTimeInterval(-604800)),
        WeeklyUsageReading(date: now, remainingPercent: 97, resetsAt: reset)
    ])
    for mode in ["adaptive", "all"] {
        let history = mode == "adaptive" ? WeeklyUsageHistory(readings:
            adaptiveFixture(before: now - 604800, reset: reset - 604800, rate: 0).readings + history.readings) : history
        for size in [CGSize(width: 1845, height: 1039), CGSize(width: 932, height: 524)] {
            let host = NSHostingView(rootView: PaceMenuView(model: model, isLargeDisplay: .constant(true),
                maximumHeight: size.height, displayScale: size.width / PaceMenuLayout.width,
                initialComparison: .history, fixedHistory: history)
                .environment(\.colorScheme, .dark).background(Color(white: 0.15)))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView = host
            window.setContentSize(size)
            host.layoutSubtreeIfNeeded()
            let scroll = try #require(findScrollView(in: host))
            let document = try #require(scroll.documentView)
            #expect(abs(document.frame.height - size.height) <= 1)
            #expect(scroll.verticalScroller?.isEnabled != true)
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            // Sample in logical dashboard points at both window and backing scales.
            let pixels = CGFloat(bitmap.pixelsWide) / PaceMenuLayout.width
            func color(_ x: Int, _ y: Int) throws -> NSColor {
                try #require(bitmap.colorAt(x: Int(CGFloat(x) * pixels), y: Int(CGFloat(y) * pixels))?
                    .usingColorSpace(.deviceRGB))
            }
            // The left dial must span at least 60 points, with a red and green end.
            for x in [18, 81] {
                let colors = try (40...76).map { try color(x, $0) }
                #expect(colors.contains { x == 18 ? $0.redComponent - $0.greenComponent > 0.2 :
                    $0.greenComponent - $0.redComponent > 0.2 })
            }
            // History, Forecast and Patterns all grow with the window.
            for range in [129...170, 210...248, 280...310] {
                let rows = try (6...22).filter { y in
                    try range.contains { x in try color(x, y).brightnessComponent > 0.65 }
                }
                #expect(rows.count >= 7, "Header range \(range), \(mode), \(size), rows \(rows)")
            }
            // Legend and runout share the strip above the expanded plot.
            let legendRows = try (88...102).filter { y in
                try (85...100).contains { x in
                    let c = try color(x, y)
                    return c.blueComponent - c.redComponent > 0.5
                }
            }
            let runoutRows = try (88...102).filter { y in
                try (360...440).contains { x in
                    let c = try color(x, y)
                    return c.redComponent - c.blueComponent > 0.5
                }
            }
            #expect(Set(legendRows).intersection(runoutRows).count >= 4)
            // Compare the two visible gaps around Pause, allowing for glyph bearings.
            let ink = try (13...452).filter { x in
                try (88...102).contains { y in try color(x, y).brightnessComponent > 0.55 }
            }
            let orange = try ink.filter { x in
                try runoutRows.contains { y in
                    let c = try color(x, y)
                    return c.redComponent - c.blueComponent > 0.5
                }
            }
            let runoutStart = try #require(orange.first)
            #expect(try #require(orange.last) >= 450)
            let beforeRunout = ink.prefix { $0 < runoutStart }
            let pauseEnd = try #require(beforeRunout.last)
            let gaps = zip(beforeRunout, beforeRunout.dropFirst()).map { $1 - $0 }
            let legendToPause = try #require(gaps.max())
            #expect(abs(legendToPause - (runoutStart - pauseEnd)) <= 3)
            // The reset line extends past the old plot edge at x = 286.
            let resetLine = try (300...310).contains { x in
                try (120...220).allSatisfy { y in try color(x, y).brightnessComponent > 0.35 }
            }
            #expect(resetLine)
            // The orange runout endpoint sits on the zero line near the window bottom.
            let endpoint = try (232...244).contains { y in
                try (65...140).contains { x in
                    let c = try color(x, y)
                    return c.redComponent > 0.85 && c.greenComponent > 0.4 && c.blueComponent < 0.35
                }
            }
            #expect(endpoint)
            // Each expiry has a bright duration above its secondary timestamp.
            for center in [181, 206, 232] {
                let hasDuration = try (center - 5...center + 5).contains { y in
                    try (405...451).contains { x in try color(x, y).brightnessComponent > 0.79 }
                }
                #expect(hasDuration)
            }
            if let directory = ProcessInfo.processInfo.environment["CODEX_PACE_RESIZE_RENDER_DIRECTORY"] {
                try bitmap.representation(using: .png, properties: [:])?.write(to:
                    URL(fileURLWithPath: directory).appendingPathComponent("history-\(mode == "all" ? "" : mode + "-")\(Int(size.height)).png"))
            }
        }
    }
}

@Test @MainActor func fullScreenFitsPaceRows() throws {
    let suite = "ScreenFit.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date(timeIntervalSince1970: 1_797_136_900)
    let reset = now.addingTimeInterval(144 * 3600 + 25 * 60)
    let banked = RateLimitResetCredit(id: "fixture", resetType: "codexRateLimits", status: "available",
                                      grantedAt: now, expiresAt: now.addingTimeInterval(14 * 86_400))
    func reading(_ used: Double, at date: Date) -> PaceSnapshot {
        PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: used, durationMinutes: 10_080, resetsAt: reset),
                     fetchedAt: date, creditBalance: "12000",
                     rateLimitResetCredits: RateLimitResetCredits(availableCount: 1, credits: [banked]))
    }
    let model = PaceViewModel(snapshot: reading(31, at: now.addingTimeInterval(-3540)),
                              now: now, pollingEnabled: false, defaults: defaults)
    model.applyFreshSnapshot(reading(34, at: now), now: now)
    model.setCreditExpirationNote(try #require(CreditExpirationNote("2026-12-31")))
    try #require(model.projectedRunoutAt != nil)
    try #require(model.visibleExpirationRows.count + model.visibleResetCountdownTargets.count == 3)
    let history = WeeklyUsageHistory(readings: adaptiveFixture(before: now - 604800, reset: reset - 604800).readings + [
        WeeklyUsageReading(date: now.addingTimeInterval(-604800), remainingPercent: 41,
                           resetsAt: reset.addingTimeInterval(-604800)),
        WeeklyUsageReading(date: now, remainingPercent: 66, resetsAt: reset)
    ])

    let snapshot = try #require(model.snapshot)
    let forecast = try #require(model.historyForecast(using: HistoryComparison(history: history, window: snapshot.weeklyWindow)))
    let gauges = AllowanceGaugeRow(snapshot: snapshot, model: model, scale: 1, forecast: forecast, horizontal: true)
    #expect(gauges.summary.range(of: #"[0-9]+\.[0-9]{4}% Active time left"#, options: .regularExpression) != nil)
    let reel = RollingWeekPercentage(value: "", window: nil, fontSize: 13, activeHours: forecast.hours)
    let pause = try #require(forecast.hours.breaks.first { $0.start > now })
    #expect(reel.units(at: now) > reel.units(at: now.addingTimeInterval(1)))
    #expect(reel.units(at: pause.start) == reel.units(at: pause.end))
    #expect(!now.paceTimestamp.contains(" at "))
    #expect(!now.paceTimestamp(date: .complete, time: .complete).contains(" at "))
    for mode in [PaceComparisonMode.timeline, .bars, .upcomingDates, .history] {
        let size = CGSize(width: 1792, height: 980)
        let host = NSHostingView(rootView: PaceMenuView(model: model, isLargeDisplay: .constant(true),
            maximumHeight: size.height, displayScale: size.width / PaceMenuLayout.width,
            initialComparison: mode, fixedHistory: history)
            .environment(\.colorScheme, .dark).background(Color(white: 0.15)))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        window.setContentSize(size)
        host.layoutSubtreeIfNeeded()
        let scroll = try #require(findScrollView(in: host))
        let document = try #require(scroll.documentView)
        #expect(abs(document.frame.height - size.height) <= 1, "\(mode.title) height \(document.frame.height)")
        #expect(scroll.verticalScroller?.isEnabled != true)
        if let directory = ProcessInfo.processInfo.environment["CODEX_PACE_RESIZE_RENDER_DIRECTORY"] {
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to:
                URL(fileURLWithPath: directory).appendingPathComponent("screen-\(mode == .bars ? "Two bars" : mode.title).png"))
        }
    }
}

@Test @MainActor func historyMenuKeepsBankedExpiryOnOneLine() throws {
    let suite = "HistoryMenu.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date(timeIntervalSince1970: 1_797_055_600)
    func height(large: Bool, extra: Int) throws -> CGFloat {
        let banked = RateLimitResetCredit(id: "fixture", resetType: "codexRateLimits", status: "available",
            grantedAt: now, expiresAt: now.addingTimeInterval(TimeInterval(12 * 86400 + extra)))
        let snapshot = PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: 62, durationMinutes: 10080,
            resetsAt: now.addingTimeInterval(5 * 86400)), fetchedAt: now, creditBalance: "12345",
            rateLimitResetCredits: RateLimitResetCredits(availableCount: 1, credits: [banked]))
        let model = PaceViewModel(snapshot: snapshot, now: now, pollingEnabled: false, defaults: defaults)
        model.applyFreshSnapshot(snapshot, now: now)
        model.setCreditExpirationNote(try #require(CreditExpirationNote("2026-12-31")))
        try #require(model.visibleExpirationRows.count == 2)
        let host = NSHostingView(rootView: PaceMenuView(model: model, isLargeDisplay: .constant(large),
            initialComparison: .history, fixedHistory: WeeklyUsageHistory(readings: []))
            .environment(\.colorScheme, .dark).background(Color(white: 0.15)))
        let size = host.fittingSize
        if let directory = ProcessInfo.processInfo.environment["CODEX_PACE_RESIZE_RENDER_DIRECTORY"] {
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless,
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to:
                URL(fileURLWithPath: directory).appendingPathComponent("menu-\(Int(size.width))-\(extra).png"))
        }
        return size.height
    }
    for large in [false, true] {
        let short = try height(large: large, extra: 0)
        let long = try height(large: large, extra: 23 * 3600 + 59 * 60)
        #expect(abs(long - short) <= 1)
    }
}

@Test @MainActor func buildDetailsFitContentEvenWithTallWindowProposal() throws {
    let suite = "BuildDetailsLayout.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = PaceViewModel(now: Date(), pollingEnabled: false, defaults: defaults)
    func size(_ message: String) throws -> CGSize {
        model.syncStatus = message
        let renderer = ImageRenderer(content: BuildDetailsView(model: model))
        renderer.proposedSize = ProposedViewSize(width: 466, height: 543)
        return try #require(renderer.nsImage).size
    }
    let normal = try size("iCloud settings sync enabled")
    let wrapped = try size(String(repeating: "Long status message. ", count: 6))
    #expect(normal.height < 180)
    #expect(wrapped.width == normal.width)
    #expect(wrapped.height > normal.height)
}

@Test @MainActor func forecastDetailsFitSparseHistoryAndPreserveQuietTimes() throws {
    let suite = "ForecastLayout.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date(timeIntervalSince1970: 1_787_181_600)
    let window = UsageWindow(usedPercent: 5, durationMinutes: 10080, resetsAt: now + 86400)
    let snapshot = PaceSnapshot(weeklyWindow: window, fetchedAt: now)
    let model = PaceViewModel(snapshot: snapshot, now: now, pollingEnabled: false, defaults: defaults)
    let chart = WeeklyHistoryChart(history: nil, snapshot: snapshot, model: model, scale: 1)
    let renderer = ImageRenderer(content: ForecastDetails(chart: chart))
    renderer.proposedSize = ProposedViewSize(width: 600, height: 800)
    let size = try #require(renderer.nsImage).size
    #expect(size.width == 378)
    #expect(size.height > 120 && size.height < 400)
    let compact = NSHostingController(rootView: ForecastDetails(chart: chart))
    let constrained = compact.sizeThatFits(in: CGSize(width: 378, height: 120))
    #expect(constrained.height <= 120)
    #expect(QuietWindow(start: 0, count: 0).scheduleTime == "None")
    #expect(QuietWindow(start: 46, count: 7).scheduleTime == "11 PM–2:30 AM")
    #expect(QuietHours.fixed.overall.label == "3 AM–6:30 AM Eastern")
}

@Test @MainActor func resetPickerBoundsRespectWholeMinutes() {
    let minute = Date(timeIntervalSince1970: 1_798_200_000)
    let now = minute + 10
    #expect(ResetOverrideEditor.bounds(now: now, reset: nil) == nil)
    #expect(ResetOverrideEditor.bounds(now: now, reset: minute + 60) == nil)
    #expect(ResetOverrideEditor.bounds(now: now, reset: minute + 61) == (minute + 60)...(minute + 60))
    #expect(ResetOverrideEditor.bounds(now: now, reset: minute + 180) == (minute + 60)...(minute + 120))
}

@Test @MainActor func resetPickerLimitsTheNativeControlAcrossNewYear() throws {
    _ = NSApplication.shared
    let now = try Date("2026-12-25T23:57:12Z", strategy: .iso8601)
    let tomorrow = try Date("2026-12-26T23:00:00Z", strategy: .iso8601)
    let reset = try Date("2027-01-01T22:49:00Z", strategy: .iso8601)
    let suite = "PaceMenuLayoutTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(tomorrow + 365 * 86_400, forKey: "manualResetAt")
    func reading(_ deadline: Date) -> PaceSnapshot {
        PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: 5, durationMinutes: 10_080,
                                               resetsAt: deadline), fetchedAt: now)
    }
    let model = PaceViewModel(snapshot: reading(reset), now: now, pollingEnabled: false, defaults: defaults)
    let panel = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    defer { panel.close() }
    let host = NSHostingView(rootView: ResetOverrideEditor(model: model))
    panel.contentView = host
    panel.setContentSize(host.fittingSize)
    func picker(in view: NSView) -> NSDatePicker? {
        if let picker = view as? NSDatePicker { return picker }
        return view.subviews.lazy.compactMap { picker(in: $0) }.first
    }
    func displayedPicker() throws -> NSDatePicker {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        return try #require(picker(in: host))
    }
    let field = try displayedPicker()
    #expect(field.minDate == now + 48)
    #expect(field.maxDate == reset - 60)
    #expect(field.dateValue == reset - 60)
    model.applyFreshSnapshot(reading(tomorrow + 30), now: now)
    let updated = try displayedPicker()
    #expect(updated.maxDate == tomorrow)
    #expect(updated.dateValue == tomorrow)
}
