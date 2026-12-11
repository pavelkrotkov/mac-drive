// SPDX-License-Identifier: GPL-3.0-or-later

/// Decide whether to continue from the source rows, before filtering drafts
/// or decrypting names. Only copy the current page, even for large shares.
struct EnumerationPage<Element> {
    let rows: [Element]
    let hasMore: Bool

    init(_ source: [Element], page: Int, size: Int) {
        guard size > 0, page >= 0, !source.isEmpty, page <= (source.count - 1) / size else {
            rows = []
            hasMore = false
            return
        }
        let start = page * size
        let end = start + min(size, source.count - start)
        rows = Array(source[start..<end])
        hasMore = end < source.count
    }
}
