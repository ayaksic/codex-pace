import AppKit
import SwiftUI

/// Independent of the main and credit-warning windows, so refreshes keep running.
@MainActor
final class UsageResetAlertPresenter {
    static let shared = UsageResetAlertPresenter()
    static let redemption = UsageResetAlertPresenter(forRedemption: true)
    private let forRedemption: Bool
    private var panel: NSPanel?

    init(forRedemption: Bool = false) {
        self.forRedemption = forRedemption
    }

    func close() { panel?.close() }

    func show() {
        if panel == nil { panel = makePanel() }
        if forRedemption { NSSound.beep() }
        NSApplication.shared.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
    }

    func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 200),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = forRedemption ? "Redeem now" : "Codex Pace"
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        if forRedemption {
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        }
        let content = NSHostingView(rootView: UsageResetAlertView(forRedemption: forRedemption) { [weak panel] in
            panel?.close()
        })
        panel.contentView = content
        panel.setContentSize(content.fittingSize)
        panel.center()
        return panel
    }
}

public struct UsageResetAlertView: View {
    private let forRedemption: Bool
    private let dismiss: () -> Void

    public init(forRedemption: Bool = false, dismiss: @escaping () -> Void) {
        self.forRedemption = forRedemption
        self.dismiss = dismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(forRedemption ? "Redeem now" : "Weekly usage reset to 100%")
                .font(.headline)
            Text(forRedemption
                ? "Your weekly allowance is at 0%. Open Codex and redeem your available banked reset."
                : "Codex reports that your full weekly usage allowance is available again.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("OK", action: dismiss)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
