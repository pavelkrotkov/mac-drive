// SPDX-License-Identifier: GPL-3.0-or-later

#if os(macOS)
import Foundation

/// One worker per extension. Don't block a File Provider callback on a potentially
/// long metadata traversal. The next extension resumes from the app group.
public actor DriveOfflineRefresh {
    // Only one anchor expiration per signal. Normal server events must still
    // flow between retries if a file cannot be decrypted or a pass is interrupted.
    private final class Wakeup: @unchecked Sendable {
        private let lock = NSLock()
        private var token: String?

        func arm(_ request: String?) {
            lock.withLock { token = request }
        }

        func consume(_ request: String) -> Bool {
            lock.withLock {
                guard token == request else { return false }
                token = nil
                return true
            }
        }
    }

    private nonisolated let wakeup = Wakeup()

    nonisolated func consumeWakeup(for preference: DriveOfflinePreference) -> Bool {
        guard let token = preference.readyRequest else { return false }
        return wakeup.consume(token)
    }

    private var worker: Task<Void, Never>?
    private var current: String?
    private var invalidated = false

    public init() {}

    public func invalidate() {
        invalidated = true
        wakeup.arm(nil)
        worker?.cancel()
        worker = nil
    }

    public func start(preference: DriveOfflinePreference,
                      discover: @escaping () async throws -> Void,
                      signal: @escaping () async throws -> Void,
                      onFailure: @escaping (Error) -> Void) {
        let request = preference.pendingRequest
        guard !invalidated, current != request else { return }
        worker?.cancel()
        current = request
        guard let request else { return }

        worker = Task { [wakeup] in
            var delay: UInt64 = 15
            while !Task.isCancelled, preference.pendingRequest == request {
                do {
                    if preference.needsDiscovery {
                        try await discover()
                        try Task.checkCancellation()
                        preference.finishDiscovery(request)
                    }
                    guard preference.readyRequest == request, !Task.isCancelled else { return }
                    wakeup.arm(request)
                    try await signal()
                } catch {
                    if Task.isCancelled { return }
                    onFailure(error)
                }
                // A successful signal alone doesn't guarantee a final page. Retry
                // missed wakeups, interrupted enumerations and transient failures.
                try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
                delay = min(delay * 2, 300)
            }
        }
    }
}
#endif
