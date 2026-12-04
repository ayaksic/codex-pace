import AppKit
import CodexPaceCore
import SwiftUI

@MainActor
final class APICreditPanel {
    static let shared = APICreditPanel()
    private var panel: NSPanel?

    func show(model: PaceViewModel, reminder: Bool = false) {
        if let panel, panel.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        self.panel = panel
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.title = reminder ? "Check API credit balance" : "API credits"
        let view = NSHostingView(rootView: APICreditEditor(model: model, reminder: reminder) { [weak panel] in
            panel?.close()
        })
        panel.contentView = view
        panel.setContentSize(view.fittingSize)
        panel.center()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }
}

struct APICreditEditor: View {
    @ObservedObject var model: PaceViewModel
    let reminder: Bool
    let dismiss: () -> Void
    @State private var openedRecord: APICreditRecord?
    @State private var amount: String
    @State private var date: String

    init(model: PaceViewModel, reminder: Bool, dismiss: @escaping () -> Void) {
        self.model = model
        self.reminder = reminder
        self.dismiss = dismiss
        _openedRecord = State(initialValue: model.apiCredit?.withoutReminder)
        _amount = State(initialValue: model.apiCredit?.balanceText ?? "")
        _date = State(initialValue: model.apiCredit?.expirationDay ?? "")
    }

    var body: some View {
        let changedElsewhere = model.apiCredit?.withoutReminder != openedRecord
        let balance = APICreditRecord.parseBalance(amount)
        let expiration = CreditExpirationNote(date)
        let valid = balance != nil && (date.isEmpty || expiration != nil)
        let sameAmount = balance != nil && balance == model.apiCredit?.balance
        let dateChanged = expiration?.isoDate != model.apiCredit?.expirationDay
        VStack(alignment: .leading, spacing: 12) {
            if reminder, let record = model.apiCredit, record.needsCheck(at: model.now), let expiry = record.expiration {
                let days = expiry.daysRemaining(at: model.now)
                Text("API credits expire in \(days) \(days == 1 ? "day" : "days"), on \(expiry.isoDate).")
            }
            if let record = model.apiCredit {
                Text("\(record.balanceText) · Last checked \(record.checkedAt.formatted(date: .abbreviated, time: .shortened))")
                    .foregroundStyle(.secondary)
            }
            Link("Open credit grants", destination: URL(string: "https://platform.openai.com/settings/organization/billing/credit-grants")!)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Text("Balance (USD)")
                    TextField("0.00", text: $amount).accessibilityLabel("API balance in US dollars")
                }
                GridRow {
                    Text("Expires at midnight")
                    TextField("YYYY-MM-DD (optional)", text: $date).accessibilityLabel("Expiration date")
                }
            }
            .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel", action: dismiss).keyboardShortcut(.cancelAction)
                Button(changedElsewhere ? "Load updated balance" : sameAmount ? (dateChanged ? "Save date" : "Confirm unchanged") : "Update balance") {
                    if changedElsewhere {
                        openedRecord = model.apiCredit?.withoutReminder
                        amount = openedRecord?.balanceText ?? ""
                        date = openedRecord?.expirationDay ?? ""
                        return
                    }
                    guard let balance, valid else { return }
                    model.saveAPICredit(balance: balance, expiration: expiration, confirmBalance: !dateChanged || !sameAmount)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!valid && !changedElsewhere)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}
