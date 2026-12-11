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
        try testFinderMenus()
    }

    static func testPolicy() {
        for marked in [false, true] {
            for inherited in [false, true] {
                let normal: NSFileProviderContentPolicy = marked ? .downloadEagerlyAndKeepDownloaded :
                    (inherited ? .inherited : .downloadLazily)
                for enabled in [false, true] {
                    for eligible in [false, true] {
                        let policy = DriveOfflinePolicy(enabled: enabled, identifier: .init("new/share"),
                                                        eligible: eligible, marked: marked, inherited: inherited)
                        let expected: NSFileProviderContentPolicy = enabled
                            ? (eligible ? .downloadEagerlyAndKeepDownloaded : .downloadLazily) : normal
                        precondition(policy.contentPolicy == expected)
                        precondition(policy.showsBadge == (expected != .downloadLazily))
                    }
                }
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
        b.setEnabled(true)
        a.setEnabled(false)
        a.finishEnumeration(a.pendingRequest!)
        precondition(a.pendingRequest == nil && !a.isEnabled && b.isEnabled)
        print("PASS  account isolation, restart, rapid toggles, future unmarked items and disable")
    }

    static func testFinderMenus() throws {
        let url = URL(fileURLWithPath: "ProtonDrive-macOS/ProtonDriveFileProviderMac/Info.plist")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as! [String: Any]
        let ext = plist["NSExtension"] as! [String: Any]
        let actions = ext["NSExtensionFileProviderActions"] as! [[String: String]]
        for action in ["keep_downloaded", "remove_download"] {
            let entry = actions.first { $0["NSExtensionFileProviderActionIdentifier"]!.hasSuffix("." + action) }!
            let rule = NSPredicate(format: entry["NSExtensionFileProviderActionActivationRule"]!)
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
