import AppKit
import CodexPaceCore
import Combine
import Foundation
import Security

@MainActor
protocol PaceCloudStore {
    func account() -> (any NSCoding & NSObjectProtocol)?
    func read() -> [String: Any]
    func put(_ data: Data, key: String)
    func refresh() -> Bool
}

@MainActor
private struct ApplePaceCloudStore: PaceCloudStore {
    let store = NSUbiquitousKeyValueStore.default
    func account() -> (any NSCoding & NSObjectProtocol)? { FileManager.default.ubiquityIdentityToken }
    func read() -> [String: Any] { store.dictionaryRepresentation }
    func put(_ data: Data, key: String) { store.set(data, forKey: key) }
    func refresh() -> Bool { store.synchronize() }
}

@MainActor
final class PaceSettingsSync {
    static let prefix = "pace.settings.v1."
    private let defaults: UserDefaults
    private let cloud: any PaceCloudStore
    private var settings: SharedPaceSettings
    private weak var model: PaceViewModel?
    private var observers = Set<AnyCancellable>()
    private let encoder = JSONEncoder()
    private let cacheKey = "paceSettingsJournal.v1"
    private let accountKey = "paceSettingsAccount.v1"
    private let heldKey = "paceSettingsHeldAfterAccountChange.v1"
    private var quotaExceeded = false
    private var applying = false
    private var mismatch = false

    // ByHost survives upgrades but a copied preferences file cannot make two Macs share a writer key.
    private static func localWriterID() -> String {
        let key = "paceSettingsWriterID" as CFString
        if let id = CFPreferencesCopyValue(key, kCFPreferencesCurrentApplication, kCFPreferencesCurrentUser,
                                           kCFPreferencesCurrentHost) as? String, UUID(uuidString: id) != nil { return id }
        let id = UUID().uuidString
        CFPreferencesSetValue(key, id as CFString, kCFPreferencesCurrentApplication,
                              kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        CFPreferencesSynchronize(kCFPreferencesCurrentApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        return id
    }

    static func live(model: PaceViewModel, defaults: UserDefaults) -> PaceSettingsSync? {
        let key = "com.apple.developer.ubiquity-kvstore-identifier" as CFString
        guard let task = SecTaskCreateFromSelf(nil), SecTaskCopyValueForEntitlement(task, key, nil) is String else {
            model.syncStatus = "Local only · iCloud signing unavailable"
            return nil
        }
        let apple = ApplePaceCloudStore()
        guard let sync = PaceSettingsSync(model: model, defaults: defaults, cloud: apple, writerID: localWriterID()) else { return nil }
        NotificationCenter.default.publisher(for: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: apple.store)
            .sink { [weak sync] note in
                let reason = note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
                Task { @MainActor in sync?.updated(reason: reason) }
            }.store(in: &sync.observers)
        for (center, name) in [(NotificationCenter.default, Notification.Name.NSUbiquityIdentityDidChange),
                               (NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification)] {
            center.publisher(for: name).sink { [weak sync] _ in
                Task { @MainActor in sync?.refresh() }
            }.store(in: &sync.observers)
        }
        return sync
    }

    init?(model: PaceViewModel, defaults: UserDefaults, cloud: any PaceCloudStore, writerID: String? = nil) {
        self.model = model
        self.defaults = defaults
        self.cloud = cloud
        encoder.outputFormatting = .sortedKeys
        if let data = defaults.data(forKey: cacheKey) {
            guard let cached = try? JSONDecoder().decode(SharedPaceSettings.self, from: data) else {
                model.syncStatus = "Sync paused · local sync history unreadable"
                return nil
            }
            settings = cached
            if let writerID, settings.writer != writerID {
                settings.writer = writerID
                persist()
            }
        } else {
            settings = SharedPaceSettings(existing: model.existingSharedSettings, now: model.now,
                                          writer: writerID ?? UUID().uuidString)
            persist()
        }
    }

    var writer: String { settings.writer }

    private func persist() {
        if let data = try? encoder.encode(settings) { defaults.set(data, forKey: cacheKey) }
    }

    private func activeAccount() -> Bool {
        model?.canResumeOriginalAccount = false
        guard let account = cloud.account() else {
            model?.syncStatus = "Local only · iCloud account unavailable"
            return false
        }
        guard let archive = try? NSKeyedArchiver.archivedData(withRootObject: account, requiringSecureCoding: false)
        else { model?.syncStatus = "Sync paused · iCloud account unavailable"; return false }
        if let saved = defaults.data(forKey: accountKey) {
            mismatch = saved != archive
            if mismatch, type(of: account) is NSSecureCoding.Type {
                // Some opaque tokens can have equivalent but different archives.
                let previous = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: [type(of: account)], from: saved) as? NSObject
                mismatch = previous?.isEqual(account) != true
            }
        } else {
            defaults.set(archive, forKey: accountKey)
        }
        if mismatch {
            model?.syncStatus = "Sync paused · iCloud account changed"
            return false
        }
        if defaults.bool(forKey: heldKey) {
            model?.syncStatus = "Sync paused · local edits since account change"
            model?.canResumeOriginalAccount = true
            return false
        }
        return true
    }

    private static let historyPrefix = "pace.history.v1."
    private var lastPublished: Date?
    private var sentOwner: String?
    private var received = [String: (data: Data, packet: HistoryPacket, received: Date)]()

    // Keep history out of the settings conflict journal. Each Mac replaces
    // only its own bounded snapshot, never a copy of the merged result.
    func exchange(_ local: HistoryPacket, encoded: Data?, partial: Bool, now: Date) -> HistoryExchange {
        guard activeAccount() else {
            received.removeAll()
            return HistoryExchange(status: "iCloud unavailable · This Mac only")
        }
        let values = cloud.read()
        let key = Self.historyPrefix + writer
        var status: String?
        var peers: [HistoryPacket] = []
        var latest: Date?
        var seen: Date?
        for (name, raw) in values where name.hasPrefix(Self.historyPrefix) && name != key {
            guard UUID(uuidString: String(name.dropFirst(Self.historyPrefix.count))) != nil,
                  let data = raw as? Data else { status = "Unrecognized iCloud history"; continue }
            if received[name]?.data != data {
                guard let packet = HistoryPacket.decode(data, now: now) else {
                    status = "Unreadable iCloud history"
                    continue
                }
                if packet.stamp >= (received[name]?.packet.stamp ?? 0) {
                    received[name] = (data,packet,now)
                }
            }
            guard let item = received[name], item.packet.owner == local.owner,
                  Double(item.packet.stamp) >= now.timeIntervalSince1970 - HistoryWindow.duration else { continue }
            peers.append(item.packet)
            latest = max(latest ?? .distantPast, Date(timeIntervalSince1970: Double(item.packet.stamp)))
            seen = max(seen ?? .distantPast, item.received)
        }
        // Decode our previous record only on startup or account change.
        let previous = sentOwner == local.owner ? nil :
            (values[key] as? Data).flatMap { HistoryPacket.decode($0, now: now) }
        if let previous, previous.owner == local.owner {
            sentOwner = local.owner
            lastPublished = Date(timeIntervalSince1970: Double(previous.stamp))
        }
        let last = sentOwner == local.owner ? lastPublished : nil
        let latestWrite = last ?? .distantPast
        if quotaExceeded {
            status = "iCloud quota exceeded · Upload paused"
        } else if partial {
            status = "Incomplete import · Upload paused"
        } else if encoded == nil {
            status = "History too large · Upload paused"
        } else if let encoded, now.timeIntervalSince(latestWrite) >= 600 {
            // Reserve space for settings and property-list overhead. Never evict a peer.
            var proposed = values
            proposed[key] = encoded
            let size = try? PropertyListSerialization.data(fromPropertyList: proposed, format: .binary, options: 0).count
            if let size, size <= 860_000, proposed.count < 950 {
                cloud.put(encoded, key: key)
                sentOwner = local.owner
                lastPublished = now
            } else {
                status = "iCloud space low · Upload paused"
            }
        }
        return HistoryExchange(peers: peers, status: status, latest: latest, received: seen)
    }

    private func updated(reason: Int?) {
        defer { model?.refreshSharedHistory() }
        quotaExceeded = reason == NSUbiquitousKeyValueStoreQuotaViolationChange
        reconcile()
    }

    func refresh() {
        defer { model?.refreshSharedHistory() }
        guard activeAccount() else { return }
        let available = cloud.refresh()
        reconcile()
        if !available { model?.syncStatus = "iCloud unavailable · changes saved locally" }
    }

    func record(_ value: PaceSettingValue, for key: PaceSetting, at date: Date) {
        guard !applying else { return }
        let active = activeAccount()
        if mismatch { defaults.set(true, forKey: heldKey) }
        // Keep an unreviewed branch concurrent with the other Mac's setup value.
        let pendingChoice = settings.conflict(for: key) != nil || defaults.bool(forKey: heldKey)
        settings.write(value, for: key, now: date, seed: pendingChoice)
        persist()
        if active { reconcile() }
    }

    func resumeOriginalAccount() {
        _ = activeAccount()
        guard model?.canResumeOriginalAccount == true else { return }
        defaults.removeObject(forKey: heldKey)
        refresh()
    }

    func resolve(_ conflict: SettingConflict, choice: SettingChoice) {
        guard activeAccount() else { return }
        reconcile()
        guard settings.conflict(for: conflict.key) == conflict, conflict.choices.contains(choice) else { return }
        settings.write(choice.change.value, for: conflict.key, now: Date())
        persist()
        reconcile()
    }

    func reconcile() {
        guard !applying, activeAccount(), let model else { return }
        let remote = cloud.read()
        var changed = false
        for (key, raw) in remote where key.hasPrefix(Self.prefix) {
            let id = String(key.dropFirst(Self.prefix.count))
            guard UUID(uuidString: id) != nil, let data = raw as? Data,
                  let entries = try? JSONDecoder().decode(MacSettings.self, from: data),
                  entries.allSatisfy({ $0.value.value.valid(for: $0.key) }) else {
                model.syncStatus = "Sync paused · unrecognized iCloud settings"
                return
            }
            if settings.receive(entries, from: id) { changed = true }
        }
        if changed { persist() }
        applying = true
        defer { applying = false }
        let conflicts = PaceSetting.allCases.compactMap { settings.conflict(for: $0) }
        model.syncConflicts = conflicts
        for key in PaceSetting.allCases where !conflicts.contains(where: { $0.key == key }) {
            if let head = settings.choices(for: key).first {
                model.applySharedSetting(head.change, for: key)
            }
        }
        if quotaExceeded { model.syncStatus = "iCloud storage limit reached · changes saved locally"; return }
        let key = Self.prefix + settings.writer
        if let local = settings.copies[settings.writer] {
            let previous = (remote[key] as? Data).flatMap { try? JSONDecoder().decode(MacSettings.self, from: $0) }
            if previous != local, let data = try? encoder.encode(local) { cloud.put(data, key: key) }
        }
        model.syncStatus = conflicts.isEmpty ? "iCloud settings sync enabled" : "Choose settings to sync"
    }
}

struct HistoryExchange {
    var peers: [HistoryPacket] = []
    var status: String?
    var latest: Date?
    var received: Date?

    var label: String {
        if let status { return status }
        guard let latest else { return "Waiting for another Mac" }
        return "Peer data · " + latest.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}
