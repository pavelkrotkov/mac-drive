// SPDX-License-Identifier: GPL-3.0-or-later

import FileProvider
import Foundation

// Tests must never write to the app group or exercise a real File Provider domain.
private final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private var data = [String: Any]()
    private let lock = NSLock()

    override func set(_ value: Any?, forKey key: String) {
        lock.withLock { data[key] = value }
    }

    override func string(forKey key: String) -> String? {
        lock.withLock { data[key] as? String }
    }

    override func dictionary(forKey key: String) -> [String: Any]? {
        lock.withLock { data[key] as? [String: Any] }
    }
}

private actor Calls {
    var events: [String] = []
    func record(_ event: String) { events.append(event) }
    func waitFor(_ expected: [String]) async throws {
        for _ in 0..<200 {
            if events == expected { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        fatalError("Expected \(expected), got \(events)")
    }
}

@main
struct OfflineTests {
    static func main() async throws {
        testPolicy()
        testRefreshPages()
        testExistingAndFutureItems()
        try testFinderMenus()
        try await testWorker()
        print("All offline tests passed")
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

    static func testRefreshPages() {
        let store = MemoryDefaults()
        let a = DriveOfflinePreference(shareID: "A", defaults: store)
        let b = DriveOfflinePreference(shareID: "B", defaults: store)
        let missing = DriveOfflinePreference(shareID: "", defaults: store)
        missing.setEnabled(true)
        precondition(!missing.isEnabled && !a.isEnabled && a.pendingRequest == nil)
        a.setEnabled(true)
        let token = a.pendingRequest!
        a.setEnabled(true)
        precondition(a.pendingRequest == token && a.needsDiscovery && !b.isEnabled)
        var pass = OfflineEnumeration()
        pass.begin(page: 0, preference: a)
        a.finishDiscovery(token)
        pass.finish(preference: a, complete: true, more: false)
        precondition(a.readyRequest == token, "Enumeration started before discovery")
        pass.begin(page: 0, preference: a)
        pass.finish(preference: a, complete: false, more: true)
        pass.begin(page: 1, preference: a)
        pass.finish(preference: a, complete: true, more: false)
        precondition(a.pendingRequest == token, "Earlier page failed")
        pass.begin(page: 0, preference: a)
        pass.finish(preference: a, complete: true, more: true)
        pass.begin(page: 2, preference: a)
        pass.finish(preference: a, complete: true, more: false)
        precondition(a.pendingRequest == token, "Missing page")
        pass.begin(page: 0, preference: a)
        pass.finish(preference: a, complete: true, more: true)
        let restarted = DriveOfflinePreference(shareID: "A", defaults: store)
        precondition(restarted.isEnabled && restarted.readyRequest == token && !restarted.needsDiscovery)
        var otherPass = OfflineEnumeration()
        otherPass.begin(page: 1, preference: restarted)
        otherPass.finish(preference: restarted, complete: true, more: false)
        precondition(restarted.pendingRequest == token, "Lost first page on restart")
        b.setEnabled(true)
        a.setEnabled(false)
        precondition(!a.needsDiscovery && a.readyRequest != nil && b.isEnabled)
        a.setEnabled(true)
        pass.begin(page: 1, preference: a)
        pass.finish(preference: a, complete: true, more: false)
        a.finishDiscovery(token)
        precondition(a.needsDiscovery && a.pendingRequest != token, "Stale acknowledgement")
        a.finishDiscovery(a.pendingRequest!)
        for page in 0..<3 {
            pass.begin(page: page, preference: a)
            pass.finish(preference: a, complete: true, more: page != 2)
            precondition((a.pendingRequest == nil) == (page == 2))
        }
        precondition(a.isEnabled && b.isEnabled)
        a.setEnabled(false)
        pass.begin(page: 0, preference: a)
        pass.finish(preference: a, complete: true, more: false)
        precondition(a.pendingRequest == nil && !a.isEnabled && b.isEnabled)
        print("PASS  account isolation, restart, missing/failed pages, rapid toggles and disable")
    }

    static func testExistingAndFutureItems() {
        for size in [150, 5_000] {
            for count in [0, 122, size - 1, size, size + 1, 2 * size + 1] {
                let pref = DriveOfflinePreference(shareID: "main", defaults: MemoryDefaults())
                pref.setEnabled(true)
                pref.finishDiscovery(pref.pendingRequest!)
                let ids = (0..<count).map { NSFileProviderItemIdentifier(rawValue: "\($0)/main") }
                var delivered = [NSFileProviderItemIdentifier]()
                var pass = OfflineEnumeration()
                var page = 0
                while true {
                    pass.begin(page: page, preference: pref)
                    let batch = EnumerationPage(ids, page: page, size: size)
                    delivered += batch.rows
                    pass.finish(preference: pref, complete: true, more: batch.hasMore)
                    if !batch.hasMore { break }
                    precondition(pref.pendingRequest != nil && batch.rows.count == size)
                    page += 1
                }
                precondition(delivered == ids && pref.pendingRequest == nil)
                // Items arriving after the initial pass have no individual or inherited pins.
                for name in ["remote-file", "remote-folder", "nested-file", "moved-item"] {
                    let id = NSFileProviderItemIdentifier(rawValue: name + "/main")
                    let policy = DriveOfflinePolicy(enabled: pref.isEnabled, identifier: id, eligible: true,
                                                    marked: false, inherited: false)
                    precondition(policy.contentPolicy == .downloadEagerlyAndKeepDownloaded)
                }
            }
        }
        print("PASS  empty and 122-item shares, 150/5000 page boundaries and future unmarked items")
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

    static func testWorker() async throws {
        let pref = DriveOfflinePreference(shareID: "A", defaults: MemoryDefaults())
        pref.setEnabled(true)
        let calls = Calls()
        let worker = DriveOfflineRefresh()
        await worker.start(preference: pref, discover: {
            throw URLError(.notConnectedToInternet)
        }, signal: { fatalError("Premature signal") }, onFailure: { _ in
            Task { await calls.record("failed") }
        })
        try await calls.waitFor(["failed"])
        await worker.invalidate()
        precondition(pref.needsDiscovery)
        let restarted = DriveOfflineRefresh()
        for _ in 0..<2 {
            await restarted.start(preference: pref, discover: {
                await calls.record("scan")
            }, signal: {
                await calls.record("signal")
            }, onFailure: { fatalError("\($0)") })
        }
        try await calls.waitFor(["failed", "scan", "signal"])
        precondition(pref.readyRequest != nil)
        precondition(restarted.consumeWakeup(for: pref))
        precondition(!restarted.consumeWakeup(for: pref), "Repeated expiration would starve ordinary events")
        pref.setEnabled(false)
        await restarted.start(preference: pref, discover: { fatalError("Disable must not scan") },
                              signal: { await calls.record("restore") }, onFailure: { fatalError("\($0)") })
        try await calls.waitFor(["failed", "scan", "signal", "restore"])
        await restarted.invalidate()
        print("PASS  offline failure recovery, duplicate requests and disable during refresh")
    }
}
