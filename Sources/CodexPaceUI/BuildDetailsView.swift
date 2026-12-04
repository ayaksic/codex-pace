import SwiftUI

struct BuildDetailsView: View {
    @ObservedObject var model: PaceViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Codex Pace \(model.appBuildInfo.version)")
                .font(.system(size: 14, weight: .medium))
            Text("Build \(model.appBuildInfo.build) · \(model.appBuildInfo.shortRevision)")
                .foregroundStyle(PaceColors.secondary)
                .textSelection(.enabled)
            Text(model.syncStatus)
                .foregroundStyle(PaceColors.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.canResumeOriginalAccount {
                Button("Sync edits with original iCloud account") {
                    model.settingsSync?.resumeOriginalAccount()
                }
            }
            if case .notLatest = model.appUpdateStatus {
                Button(model.isInstallingUpdate ? "Updating…" : "Update and Relaunch") {
                    Task { await model.updateAndRelaunch() }
                }
                .disabled(model.isInstallingUpdate)
            }
            Button(model.appUpdateStatus == .checking ? "Checking…" : "Check for updates") {
                Task { await model.checkForUpdates() }
            }
            .disabled(model.appUpdateStatus == .checking || model.isInstallingUpdate)
            Text(model.isInstallingUpdate ? "Preparing the new app…" : (model.installError ?? model.appUpdateStatusText))
                .foregroundStyle(model.installError == nil ? model.appUpdateStatus.color : PaceColors.warning)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12))
        .frame(idealWidth: 208, maxWidth: 240, alignment: .leading)
        .padding(16)
    }
}

extension AppUpdateStatus {
    var color: Color {
        switch self {
        case .latest: PaceColors.success
        case .notLatest, .failed: PaceColors.warning
        default: PaceColors.secondary
        }
    }
}
