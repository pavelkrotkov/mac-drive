// Copyright (c) 2023 Proton AG
//
// This file is part of Proton Drive.
//
// Proton Drive is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// Proton Drive is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with Proton Drive. If not, see https://www.gnu.org/licenses/.

import FileProvider
import PDCore

protocol EnumeratorWithItemsFromDB {
    associatedtype Model: NodesListing
}

/// "Item" enumerations are when listing the contents of a directory.
extension EnumeratorWithItemsFromDB {

    func fetchPageFromDB(_ containerType: FileOperationEvent.ContainerType, _ page: Int, pageSize: Int, observers: [NSFileProviderEnumerationObserver], model: Model,
                         pageResult: (_ complete: Bool, _ more: Bool) -> Void = { _, _ in }) {
        Log.trace()

        let allChildren = model.childrenObserver.fetchedObjects
        Log.info("Fetched \(allChildren.count) nodes from DB", domain: .enumerating)

        let batch = EnumerationPage(allChildren, page: page, size: pageSize)
        guard !batch.rows.isEmpty else {
            pageResult(page == 0, false)
            Log.event(.enumerateItems(.succeeded(.init(containerType: containerType, itemEnumerationMode: .db, enumeratedItemIDs: [], hasMorePages: false))))
            observers.forEach { $0.finishEnumerating(upTo: nil) }
            return
        }
        var children = batch.rows

        guard let moc = allChildren.first?.managedObjectContext else {
            pageResult(false, false)
            Log.event(.enumerateItems(.failed(.init(containerType: containerType, errorMessage: "No MOC for allChildren"))))
            observers.forEach { $0.finishEnumerating(upTo: nil) }
            return
        }

        #if os(macOS)
        moc.performAndWait {
            // exclude drafts from enumeration
            children = children.filter {
                guard let file = $0 as? File else { return true }
                return !file.isDraft()
            }
        }
        #endif

        let items = children.compactMap {
            do {
                return try NodeItem(node: $0)
            } catch {
                model.reportDecryptionError(for: $0, underlyingError: error)
                return nil
            }
        }
        observers.forEach { $0.didEnumerate(items) }

        let hasMorePages = batch.hasMore
        pageResult(items.count == children.count, hasMorePages)

        Log.event(.enumerateItems(.succeeded(.init(containerType: containerType, itemEnumerationMode: .db, enumeratedItemIDs: items.map(\.itemIdentifier.logIdentifier), hasMorePages: hasMorePages))))

        guard hasMorePages else {
            observers.forEach { $0.finishEnumerating(upTo: nil) }
            return
        }

        let nextPage = page + 1
        let providerPage = NSFileProviderPage(nextPage)
        observers.forEach { $0.finishEnumerating(upTo: providerPage) }
    }
}
