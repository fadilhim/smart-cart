//
//  CartCommandService.swift
//  cart_device
//

import Foundation
import SwiftData
import SharedLogic

/// Storage failures around an otherwise fine cart command. The domain never hears about these: a command
/// can be perfectly valid and still not reach the disk.
enum CartCommandServiceError: Error, LocalizedError {
    /// No active `CartSession` row, so there is no cart to read or write.
    case missingSession
    /// The catalog could not be built, for example because two products share a barcode.
    case catalogUnavailable(Error)
    /// The persisted cart could not be read, so no command could be evaluated against it.
    case readFailed(Error)
    /// The cart could not be written. Nothing from the command is durable.
    case saveFailed(Error)

    var message: String {
        switch self {
        case .missingSession: "The cart session is not ready."
        case .catalogUnavailable: "The product catalog could not be loaded."
        case .readFailed: "The cart could not be read."
        case .saveFailed: "The cart could not be saved."
        }
    }

    var errorDescription: String? { message }
}

/// The answer to one cart mutation, including the case the domain cannot express: a valid command that
/// could not be persisted.
enum CartMutationResult {
    /// The processor answered. `.applied` and `.duplicate` are already on disk when this is returned.
    case answered(CartCommandResult)
    case failed(CartCommandServiceError)

    /// True only when the change is durable, so a relaunch would still find it. A `.failed` or rejected
    /// command is never a success.
    var isPersisted: Bool {
        switch self {
        case .answered(.applied(_, _)), .answered(.duplicate(_, _)): true
        case .answered(.rejected(_, _)), .failed: false
        }
    }
}

/// What the cart publishes a snapshot to after every applied command. `CartServer` is the real one; the
/// service only needs the one method, which keeps it free of the transport.
@MainActor
protocol CartSnapshotPublishing: AnyObject {
    func sendSnapshot(_ snapshot: CartSnapshot)
}

/// The single writer for cart state on this cart.
///
/// Every cart change is one `CartCommand` judged by `CartCommandProcessor`; nothing else writes cart
/// rows. The write order is what makes "no acknowledged mutation that is not persisted" true:
///
/// 1. load the authoritative cart, the catalog and the receipt journal from the database,
/// 2. let the processor decide (a rejection or a retry stops here and writes nothing),
/// 3. write the resulting lines, the session revision, the receipt and the `GroceryItem` projection, and
///    save them in one go, so none of them can be durable without the others,
/// 4. only then publish a snapshot, so the phone never hears about a cart the cart itself forgot.
///
/// A failed save rolls the context back to the last saved state and reports `CartCommandServiceError`:
/// the caller is never told a change happened.
@MainActor
final class CartCommandService {
    /// Receipts kept in memory, and reloaded at start. Past this many, the oldest receipt is forgotten, so
    /// a retry older than that is answered as a new command (and is refused as a stale revision).
    private static let journalCapacity = 256

    private let context: ModelContext
    private let sessionID: UUID

    /// Where a snapshot goes after each applied command. `HomeScreen` points this at the phone server; with
    /// no publisher, or no peer connected, publishing is a no-op.
    weak var publisher: (any CartSnapshotPublishing)?

    /// Fails when the cart has no active session, because there is then no cart to read or write.
    /// `ContentView` creates exactly one active session before any cart screen appears.
    init?(context: ModelContext) {
        var descriptor = FetchDescriptor<CartSession>(predicate: #Predicate { $0.lifecycleState == "active" })
        descriptor.fetchLimit = 1
        guard let session = try? context.fetch(descriptor).first else { return nil }
        self.context = context
        self.sessionID = session.sessionID
    }

    // MARK: - Commands

    /// Applies one cart command.
    ///
    /// `.answered(.applied)` means the lines, the revision and the receipt are saved. `.answered(.rejected)`
    /// and `.answered(.duplicate)` mean nothing was written. `.failed` means nothing was written *and* the
    /// cart could not be read or saved; the stored cart still reads as it did before the command.
    @discardableResult
    func apply(_ kind: CartCommandKind) -> CartMutationResult {
        let loaded: LoadedCart
        do {
            loaded = try load()
        } catch let error as CartCommandServiceError {
            return .failed(error)
        } catch {
            return .failed(.readFailed(error))
        }

        var processor = CartCommandProcessor(catalog: loaded.catalog, journal: loaded.journal)
        let command = CartCommand(expectedRevision: loaded.cart.revision, kind: kind)
        let result = processor.apply(command, to: loaded.cart)

        guard case let .applied(cart, receipt) = result else {
            // Refusals and retries write nothing: the stored cart already is what the caller must see.
            return .answered(result)
        }

        do {
            try save(cart: cart, receipt: receipt, catalog: loaded.catalog)
        } catch let error as CartCommandServiceError {
            context.rollback()
            return .failed(error)
        } catch {
            // Nothing is cached in memory, so discarding the failed changes leaves the in-memory state
            // equal to the database again, which is exactly the cart the caller is told about.
            context.rollback()
            return .failed(.saveFailed(error))
        }

        publisher?.sendSnapshot(snapshot(of: cart))
        return .answered(result)
    }

    // MARK: - Reads

    /// The persisted cart as the phone sees it: lines in first-added order plus the revision.
    ///
    /// A read failure answers an empty cart so a caller that clears the cart line by line removes nothing
    /// rather than guessing at lines it could not read.
    func snapshot() -> CartSnapshot {
        guard let cart = try? loadCart() else {
            return CartSnapshot(sessionID: sessionID, revision: 0)
        }
        return snapshot(of: cart)
    }

    private func snapshot(of cart: Cart) -> CartSnapshot {
        CartSnapshot(
            sessionID: sessionID,
            revision: cart.revision,
            cart: cart.lines.map { CartSnapshotLine(productID: $0.productID.rawValue, quantity: $0.quantity) }
        )
    }

    private struct LoadedCart {
        let cart: Cart
        let catalog: Catalog
        let journal: CartCommandJournal
    }

    private func load() throws -> LoadedCart {
        let cart = try loadCart()
        let catalog: Catalog
        do {
            catalog = try loadCatalog()
        } catch {
            throw CartCommandServiceError.catalogUnavailable(error)
        }
        let journal: CartCommandJournal
        do {
            journal = try loadJournal()
        } catch {
            throw CartCommandServiceError.readFailed(error)
        }
        return LoadedCart(cart: cart, catalog: catalog, journal: journal)
    }

    private func loadCart() throws -> Cart {
        guard let session = try fetchActiveSession() else { throw CartCommandServiceError.missingSession }
        let lines: [PersistedCartLine]
        do {
            lines = try loadLines()
        } catch {
            throw CartCommandServiceError.readFailed(error)
        }
        return Cart(
            lines: lines.map { CartLine(productID: ProductID($0.productID), quantity: $0.quantity) },
            revision: UInt64(max(session.revision, 0))
        )
    }

    /// The product table as a domain catalog. `ProductDefinition.price` is a `Double` but prices are whole
    /// rupiah (the catalog has no subunit), so each one is rounded to the nearest rupiah and the domain
    /// only ever sees integer money.
    private func loadCatalog() throws -> Catalog {
        let products = try context.fetch(FetchDescriptor<ProductDefinition>())
        return try Catalog(products: products.map { product in
            CatalogProduct(
                productID: ProductID(product.barcode),
                displayName: product.name,
                unitPrice: Money(amount: Int(product.price.rounded()))
            )
        })
    }

    /// Rebuilds the journal from persisted receipts so a retry is still recognised after a relaunch.
    /// Revisions only grow, so ordering by `appliedRevision` reloads receipts in the order they were applied,
    /// which is what the journal's eviction order depends on.
    private func loadJournal() throws -> CartCommandJournal {
        var descriptor = FetchDescriptor<PersistedCommandReceipt>(
            sortBy: [SortDescriptor(\.appliedRevision, order: .reverse)]
        )
        descriptor.fetchLimit = Self.journalCapacity
        let records = try context.fetch(descriptor).reversed()

        var journal = CartCommandJournal(maximumEntries: Self.journalCapacity)
        let decoder = JSONDecoder()
        for record in records {
            // A receipt that no longer decodes costs only duplicate protection for that one command, so it
            // is skipped instead of failing the whole cart.
            guard let receipt = try? decoder.decode(CartCommandReceipt.self, from: record.payload) else { continue }
            journal.record(receipt)
        }
        return journal
    }

    private func fetchActiveSession() throws -> CartSession? {
        let activeSessionID = sessionID
        let descriptor = FetchDescriptor<CartSession>(predicate: #Predicate { $0.sessionID == activeSessionID })
        return try context.fetch(descriptor).first
    }

    private func loadLines() throws -> [PersistedCartLine] {
        let activeSessionID = sessionID
        let descriptor = FetchDescriptor<PersistedCartLine>(
            predicate: #Predicate { $0.sessionID == activeSessionID },
            sortBy: [SortDescriptor(\.position)]
        )
        return try context.fetch(descriptor)
    }

    // MARK: - Writes

    /// Writes the decided cart in one save: the lines, the session revision, the receipt and the derived
    /// `GroceryItem` rows. Either all of it lands or none of it does.
    ///
    /// The receipt is written in the same save as the cart rather than afterwards, because both are
    /// ordinary rows in the same context. That ordering is free here: the receipt describes a change that
    /// is committed with it, so a crashed save leaves neither.
    private func save(cart: Cart, receipt: CartCommandReceipt, catalog: Catalog) throws {
        guard let session = try fetchActiveSession() else { throw CartCommandServiceError.missingSession }

        let rows = try loadLines()
        let storedProductIDs = Set(cart.lines.map(\.productID.rawValue))
        var rowsByProductID: [String: PersistedCartLine] = [:]
        for row in rows { rowsByProductID[row.productID] = row }
        for row in rows where !storedProductIDs.contains(row.productID) {
            context.delete(row)
        }
        for (position, line) in cart.lines.enumerated() {
            let productID = line.productID.rawValue
            if let row = rowsByProductID[productID] {
                row.quantity = line.quantity
                row.position = position
            } else {
                context.insert(PersistedCartLine(
                    productID: productID,
                    sessionID: sessionID,
                    quantity: line.quantity,
                    position: position
                ))
            }
        }

        session.revision = Int64(clamping: cart.revision)
        session.updatedAt = Date()

        context.insert(try PersistedCommandReceipt(receipt: receipt))
        try project(lines: cart.lines, catalog: catalog)
        try context.save()
    }

    /// Rewrites the view rows so they show exactly the authoritative cart: one `GroceryItem` per line in
    /// first-added order, matched by barcode, and every row that no line claims deleted. This is the only
    /// place `GroceryItem` is written; it is a projection of the cart, not a record of it.
    private func project(lines: [CartLine], catalog: Catalog) throws {
        let rows = try context.fetch(FetchDescriptor<GroceryItem>())
        var rowsByBarcode: [String: GroceryItem] = [:]
        for row in rows {
            guard let barcode = row.barcode else { continue }
            rowsByBarcode[barcode] = row
        }

        var projectedRowIDs: Set<UUID> = []
        for line in lines {
            guard let product = catalog.product(for: line.productID) else { continue }
            let barcode = line.productID.rawValue
            let price = Double(product.unitPrice.amount)
            if let row = rowsByBarcode[barcode], !projectedRowIDs.contains(row.id) {
                row.name = product.displayName
                row.price = price
                row.quantity = line.quantity
                projectedRowIDs.insert(row.id)
            } else {
                let row = GroceryItem(barcode: barcode, name: product.displayName, price: price, quantity: line.quantity)
                context.insert(row)
                projectedRowIDs.insert(row.id)
            }
        }
        for row in rows where !projectedRowIDs.contains(row.id) {
            context.delete(row)
        }
    }
}
