import AppKit
import CodexPaceUI
import SwiftUI

private enum PaceWindow {
    static let id = "pace-window"
}

@main
struct CodexPaceMenuApp: App {
    @StateObject private var menu = MenuBarPresentation(
        model: PaceViewModel(workloadStore: .local, enableCloudSync: true, opensAdaptiveHistory: true)
    )
    @AppStorage("largeDisplayEnabled") private var isLargeDisplay = false

    var body: some Scene {
        Window("Codex Pace", id: PaceWindow.id) {
            PaceMainWindowView(model: menu.model, isLargeDisplay: $isLargeDisplay)
        }
        .windowResizability(.automatic)
        .defaultSize(width: 466, height: 380)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Toggle Window Size (1× / 2×)") {
                    isLargeDisplay.toggle()
                }
            }
        }

        MenuBarExtra {
            MenuBarContent(model: menu.model)
        } label: {
            let label = menu.label
            Text(label.text)
                .font(PaceTypography.font(size: 13, weight: .medium))
                .monospacedDigit()
                .accessibilityLabel(label.accessibilityLabel)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct WindowAccessor: NSViewRepresentable {
    let onResolve: @MainActor (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        NSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            onResolve(nsView.window)
        }
    }
}

private struct MenuBarContent: View {
    let model: PaceViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @StateObject private var resizeCoordinator = PaceWindowSizer()
    @State private var maximumContentHeight = (NSScreen.main?.visibleFrame.height ?? 800) - 40

    var body: some View {
        PaceMenuView(model: model, maximumHeight: maximumContentHeight) {
            openWindow(id: PaceWindow.id)
            dismiss()
            DispatchQueue.main.async {
                NSApplication.shared.activate(ignoringOtherApps: true)
            }
        }
        .background {
            WindowAccessor { window in
                resizeCoordinator.window = window
                if let window, let screen = window.screen {
                    maximumContentHeight = screen.visibleFrame.height - (window.frame.height - window.contentLayoutRect.height)
                }
            }
        }
        .onPreferenceChange(PaceContentSizeKey.self) { size in
            DispatchQueue.main.async {
                resizeCoordinator.updateContentSize(size)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification)) { notification in
            if let window = notification.object as? NSWindow,
               window === resizeCoordinator.window, let screen = window.screen {
                maximumContentHeight = screen.visibleFrame.height - (window.frame.height - window.contentLayoutRect.height)
            }
        }
    }
}
