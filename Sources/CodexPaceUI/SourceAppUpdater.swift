import AppKit
import Darwin
import Foundation

struct SourceUpdateError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum SourceAppUpdater {
    @MainActor
    static func run(installedRevision: String, target: String) async throws {
        let app = URL(fileURLWithPath: "/Applications/Codex Pace.app")
        guard Bundle.main.bundleURL.standardizedFileURL == app.standardizedFileURL,
              let helper = Bundle.main.url(forResource: "prepare-update", withExtension: "sh") else {
            throw SourceUpdateError("Open the installed copy in Applications to update.")
        }
        let checkout = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/codex-pace")
        try await install(app: app, checkout: checkout, helper: helper,
                          installedRevision: installedRevision, target: target, launch: openNewInstance)
        NSApp.terminate(nil)
    }

    @MainActor
    static func openNewInstance(_ url: URL) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        let launched = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        guard launched.processIdentifier != ProcessInfo.processInfo.processIdentifier, !launched.isTerminated else {
            throw SourceUpdateError("The updated app did not start.")
        }
    }

    static func install(app: URL, checkout: URL, helper: URL, installedRevision: String, target: String,
                        launch: @MainActor (URL) async throws -> Void) async throws {
        // Cooperative lock between running copies. macOS releases it if the app exits.
        let lock = open(checkout.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard lock >= 0 else { throw SourceUpdateError("Could not open the Codex Pace checkout in Documents.") }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw SourceUpdateError("Another update is in progress.") }

        let files = FileManager.default
        let scratch = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                    appropriateFor: app, create: true)
        let staged = scratch.appendingPathComponent(app.lastPathComponent)
        var keepRecoveryCopy = false
        defer { if !keepRecoveryCopy { try? files.removeItem(at: scratch) } }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-f", helper.path, checkout.path, installedRevision, target, staged.path, app.path]
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let message = try output.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let detail = String(decoding: message, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw SourceUpdateError(detail.isEmpty ? "Could not prepare the update." : detail)
        }

        // Read from disk, since Bundle.main still describes the process that started us.
        let plist = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        guard info?["CodexPaceSourceRevision"] as? String == installedRevision,
              info?["CodexPaceSourceState"] as? String == "clean" else {
            throw SourceUpdateError("The installed app changed. Reopen it before updating.")
        }
        // Same-volume exchange preserves the previous bundle until the new instance opens.
        guard renamex_np(staged.path, app.path, UInt32(RENAME_SWAP)) == 0 else {
            throw SourceUpdateError("Could not replace Codex Pace. Check write access to Applications.")
        }
        do {
            try await launch(app)
        } catch {
            guard renamex_np(staged.path, app.path, UInt32(RENAME_SWAP)) == 0 else {
                keepRecoveryCopy = true
                throw SourceUpdateError("Relaunch failed. The previous app is at \(staged.path).")
            }
            throw SourceUpdateError("Relaunch failed. The previous app was restored.")
        }
    }
}
