import SwiftUI

struct SettingsConflictView: View {
    @ObservedObject var model: PaceViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let conflict = model.syncConflicts.first {
                Text(conflict.key == .apiCredit ? "Choose API credits for both Macs" : "Choose \(conflict.key.title.lowercased()) for both Macs")
                    .font(.headline)
                let local = model.settingsSync?.writer
                let ordered = conflict.choices.filter { $0.id == local } + conflict.choices.filter { $0.id != local }
                ForEach(ordered) { choice in
                    Button {
                        model.settingsSync?.resolve(conflict, choice: choice)
                        if model.syncConflicts.isEmpty { dismiss() }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(choice.id == local ? "This Mac" : "Other Mac")
                                .fontWeight(.medium)
                            Text(choice.change.value.description)
                                .multilineTextAlignment(.leading)
                                .lineLimit(nil)
                                .fixedSize(horizontal: false, vertical: true)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(4)
                    }
                }
            } else {
                Text("Settings reconciled").font(.headline)
            }
            HStack {
                Spacer()
                Button(model.syncConflicts.isEmpty ? "Done" : "Decide later") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
        .frame(width: 360)
    }
}
