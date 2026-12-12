// SPDX-License-Identifier: GPL-3.0-or-later

import FileProvider
import Foundation

// Tests must never write to the app group or exercise a real File Provider domain.
private final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private var data = [String: Any]()

    override func set(_ value: Any?, forKey key: String) {
        data[key] = value
    }

    override func string(forKey key: String) -> String? {
        data[key] as? String
    }

    override func dictionary(forKey key: String) -> [String: Any]? {
        data[key] as? [String: Any]
    }
}

@main
struct OfflineTests {
    static func main() throws {
        testPolicy()
        testPreference()
        testRestartAndRapidToggles()
        try testFinderMenus()
    }

    static func testPolicy() {
        let pins: [(Bool, Bool, NSFileProviderContentPolicy)] = [
            (false, false, .downloadLazily), (false, true, .inherited),
            (true, false, .downloadEagerlyAndKeepDownloaded), (true, true, .downloadEagerlyAndKeepDownloaded)
        ]
        for (marked, inherited, normal) in pins {
            for (enabled, eligible, expected) in [(false, false, normal), (false, true, normal),
                                                  (true, false, .downloadLazily), (true, true, .downloadEagerlyAndKeepDownloaded)] {
                let policy = DriveOfflinePolicy(enabled: enabled, identifier: .init("new/share"),
                                                eligible: eligible, marked: marked, inherited: inherited)
                precondition(policy.contentPolicy == expected)
                precondition(policy.showsBadge == (expected != .downloadLazily))
            }
        }
        let root = DriveOfflinePolicy(enabled: true, identifier: .rootContainer, eligible: true, marked: false, inherited: false)
        precondition(!root.showsBadge && root.contentPolicy == .downloadLazily)
        print("PASS  root exclusion and 16 combinations of global, individual, inherited and eligible")
    }

    static func testPreference() {
        let store = MemoryDefaults()
        let a = DriveOfflinePreference(shareID: "A", defaults: store)
        let b = DriveOfflinePreference(shareID: "B", defaults: store)
        let missing = DriveOfflinePreference(shareID: "", defaults: store)
        missing.setEnabled(true)
        precondition(!missing.isEnabled && !a.isEnabled && a.pendingRequest == nil)
        a.setEnabled(true)
        let first = a.pendingRequest!
        a.setEnabled(true)
        precondition(a.pendingRequest == first && !b.isEnabled)

        b.setEnabled(true)
        a.setEnabled(false)
        a.finishEnumeration(a.pendingRequest!)
        precondition(a.pendingRequest == nil && !a.isEnabled && b.isEnabled)
        print("PASS  missing share, account isolation and disable")
    }

    static func testRestartAndRapidToggles() {
        let store = MemoryDefaults()
        let a = DriveOfflinePreference(shareID: "A", defaults: store)
        a.setEnabled(true)
        let first = a.pendingRequest!
        let restarted = DriveOfflinePreference(shareID: "A", defaults: store)
        precondition(restarted.pendingRequest == first)
        a.setEnabled(false)
        a.setEnabled(true)
        restarted.finishEnumeration(first)
        precondition(a.pendingRequest != nil && a.pendingRequest != first)
        a.finishEnumeration(a.pendingRequest!)
        precondition(a.pendingRequest == nil && a.isEnabled)

        let futureItem = DriveOfflinePolicy(enabled: restarted.isEnabled, identifier: .init("new/A"),
                                            eligible: true, marked: false, inherited: false)
        precondition(futureItem.contentPolicy == .downloadEagerlyAndKeepDownloaded)
        print("PASS  restart, rapid toggles and future unmarked items")
    }

    static func finderRules() throws -> [NSPredicate] {
        let url = URL(fileURLWithPath: "ProtonDrive-macOS/ProtonDriveFileProviderMac/Info.plist")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as! [String: Any]
        let ext = plist["NSExtension"] as! [String: Any]
        let actions = ext["NSExtensionFileProviderActions"] as! [[String: String]]
        return ["keep_downloaded", "remove_download"].map { action in
            let entry = actions.first { $0["NSExtensionFileProviderActionIdentifier"]!.hasSuffix("." + action) }!
            return NSPredicate(format: entry["NSExtensionFileProviderActionActivationRule"]!)
        }
    }

    static func testFinderMenus() throws {
        for rule in try finderRules() {
            for enabled in [false, true] {
                for root in [false, true] {
                    let item: [String: Any] = [
                        "itemIdentifier": root ? "NSFileProviderRootContainerItemIdentifier" : "file/share",
                        "userInfo": ["drive_offline": enabled, "keep_downloaded": false, "inherit_keep_downloaded": false],
                        "isUploaded": true, "isDownloaded": true, "isDownloading": false
                    ]
                    precondition(rule.evaluate(with: ["fileproviderItems": [item]]) == (!root && !enabled))
                }
            }
        }
        print("PASS  Finder action predicates for files and root with both settings")
    }
}
