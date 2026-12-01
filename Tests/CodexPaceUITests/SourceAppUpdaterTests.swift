import AppKit
import Testing
@testable import CodexPaceUI

@Test(arguments: [true, false])
@MainActor
func swapsEntireBundleAndRestoresOnLaunchFailure(launchSucceeds: Bool) async throws {
    let files = FileManager.default
    let scratch = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: scratch, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: scratch) }
    let app = scratch.appendingPathComponent("Update Fixture.app")
    let contents = app.appendingPathComponent("Contents")
    try files.createDirectory(at: contents, withIntermediateDirectories: true)
    let plist = contents.appendingPathComponent("Info.plist")
    try PropertyListSerialization.data(fromPropertyList: [
        "CodexPaceSourceRevision": "old", "CodexPaceSourceState": "clean",
    ], format: .xml, options: 0).write(to: plist)
    let oldOnly = contents.appendingPathComponent("old-only")
    try Data().write(to: oldOnly)
    let helper = scratch.appendingPathComponent("fixture.zsh")
    try #"""
        set -eu
        mkdir -p "$4/Contents"
        cp "$1/Update Fixture.app/Contents/Info.plist" "$4/Contents/"
        plutil -replace CodexPaceSourceRevision -string "$3" "$4/Contents/Info.plist"
        """#.write(to: helper, atomically: true, encoding: .utf8)
    var launchAttempted = false
    do {
        try await SourceAppUpdater.install(app: app, checkout: scratch, helper: helper,
                                           installedRevision: "old", target: "new") { url in
            launchAttempted = true
            #expect(url == app)
            #expect(!files.fileExists(atPath: oldOnly.path))
            if !launchSucceeds { throw SourceUpdateError("Fixture launch failure") }
        }
        #expect(launchSucceeds)
    } catch {
        #expect(!launchSucceeds)
        #expect(error.localizedDescription.contains("previous app was restored"))
    }
    #expect(launchAttempted)
    let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: String]
    #expect(info?["CodexPaceSourceRevision"] == (launchSucceeds ? "new" : "old"))
    #expect(files.fileExists(atPath: oldOnly.path) == !launchSucceeds)
}
