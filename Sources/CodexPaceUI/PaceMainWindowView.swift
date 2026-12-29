import AppKit
import SwiftUI

/// Width controls the continuous scale while manual resizing preserves the
/// content aspect ratio. Row changes fit the height at the chosen width;
/// content scrolls once the available screen height is reached.
public struct PaceMainWindowView: View {
    public static let defaultWidth = PaceMenuLayout.width * 2

    private let model: PaceViewModel
    @StateObject private var updates = DashboardUpdates()
    @StateObject private var sizer = PaceWindowSizer(allowsManualResize: true)
    @State private var awaitingFirstReading = true
    @State private var initialContentSize: CGSize?
    @State private var latestMeasurement = PaceNaturalMeasurement()

    public init(model: PaceViewModel) {
        self.model = model
    }

    public var body: some View {
        GeometryReader { geometry in
            PaceMenuView(
                model: model,
                maximumHeight: geometry.size.height,
                displayScale: geometry.size.width / PaceMenuLayout.width
            )
        }
        .dashboardUpdates(model, updates)
        .frame(minWidth: PaceMenuLayout.width, minHeight: PaceMenuLayout.minimumWindowHeight)
        .background {
            MainWindowAccessor { window in
                guard sizer.window !== window else { return }
                sizer.window = window
                initialContentSize = window?.contentLayoutRect.size
                fitFirstReadingIfReady()
            }
        }
        .onPreferenceChange(PaceNaturalContentSizeKey.self) { measurement in
            DispatchQueue.main.async {
                latestMeasurement = measurement
                sizer.updateContentSize(measurement.size,
                    resizeForContentChanges: !awaitingFirstReading)
                fitFirstReadingIfReady()
            }
        }
    }

    private func fitFirstReadingIfReady() {
        guard awaitingFirstReading, latestMeasurement.hasReading, let window = sizer.window else { return }
        awaitingFirstReading = false
        // The readiness flag and size come from the same layout pass, so a fast
        // refresh cannot fit the older loading view. Respect a resize while waiting.
        if window.contentLayoutRect.size == initialContentSize {
            let available = window.screen?.visibleFrame.width ?? Self.defaultWidth
            let width = max(PaceMenuLayout.width, min(Self.defaultWidth, available))
            sizer.usePreset(scale: width / PaceMenuLayout.width)
        }
    }
}

private struct MainWindowAccessor: NSViewRepresentable {
    let onResolve: @MainActor (NSWindow?) -> Void

    func makeNSView(context: Context) -> WindowTrackingView {
        WindowTrackingView(onResolve: onResolve)
    }

    func updateNSView(_ nsView: WindowTrackingView, context: Context) {
        nsView.onResolve = onResolve
    }

    final class WindowTrackingView: NSView {
        var onResolve: @MainActor (NSWindow?) -> Void

        init(onResolve: @escaping @MainActor (NSWindow?) -> Void) {
            self.onResolve = onResolve
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                onResolve(window)
            }
        }
    }
}
