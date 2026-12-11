// SPDX-License-Identifier: GPL-3.0-or-later

#if os(macOS)
import FileProvider
import Foundation

/// Individual pins stay in Core Data. The Mac-only override belongs to the main
/// share, which also identifies the account across File Provider domain rebuilds.
public struct DriveOfflinePreference {
    private let defaults: UserDefaults
    private let shareID: String

    public init(shareID: String, defaults: UserDefaults) {
        self.shareID = shareID
        self.defaults = defaults
    }

    // The app alone writes requests. An old extension finishing a scan or a page
    // cannot acknowledge a newer toggle, even after on -> off -> on.
    public var isEnabled: Bool { request?.hasPrefix("on:") == true }

    public func setEnabled(_ enabled: Bool) {
        guard !shareID.isEmpty, isEnabled != enabled else { return }
        var requests = defaults.driveOfflineRequests
        requests[shareID] = (enabled ? "on:" : "off:") + UUID().uuidString
        defaults.set(requests, forKey: "driveOfflineRequests")
    }

    private var request: String? {
        guard !shareID.isEmpty else { return nil }
        return defaults.driveOfflineRequests[shareID]
    }

    public var pendingRequest: String? {
        guard let request, defaults.string(forKey: "driveOfflineApplied." + shareID) != request else { return nil }
        return request
    }

    func finishEnumeration(_ token: String) {
        guard pendingRequest == token else { return }
        defaults.set(token, forKey: "driveOfflineApplied." + shareID)
    }
}

public extension UserDefaults {
    @objc dynamic var driveOfflineRequests: [String: String] {
        dictionary(forKey: "driveOfflineRequests") as? [String: String] ?? [:]
    }
}

/// Derive Finder metadata and the system content policy from the same snapshot.
struct DriveOfflinePolicy {
    let contentPolicy: NSFileProviderContentPolicy
    var showsBadge: Bool { contentPolicy != .downloadLazily }

    init(enabled: Bool, identifier: NSFileProviderItemIdentifier, eligible: @autoclosure () -> Bool,
         marked: Bool, inherited: Bool) {
        if enabled {
            // Explicitly override inheritance for unsupported children of an eager folder.
            contentPolicy = identifier != .rootContainer && eligible() ? .downloadEagerlyAndKeepDownloaded : .downloadLazily
        } else if marked {
            contentPolicy = .downloadEagerlyAndKeepDownloaded
        } else {
            contentPolicy = inherited ? .inherited : .downloadLazily
        }
    }
}
#endif
