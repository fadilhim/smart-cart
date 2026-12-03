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
    /// Cart rows written before commands were persisted, at least one of which is not a catalog product. Nothing
    /// is dropped, because dropping it would delete part of a real cart: the cart needs a manual reset.
    case legacyCartUnreadable(rows: [String])
    /// A catalog price that cannot be turned into whole rupiah.
    case invalidProductPrice(productID: ProductID, price: Double)
    /// A product's promotion columns that the pricing module refuses as a rule. Reported rather than skipped:
    /// dropping the rule would charge the shopper more than the shelf promised.
    case invalidPromotion(productID: ProductID)

    var message: String {
        switch self {
        case .missingSession: "The cart session is not ready."
        case .catalogUnavailable: "The product catalog could not be loaded."
        case .readFailed: "The cart could not be read."
        case .saveFailed: "The cart could not be saved."
        case .legacyCartUnreadable(let rows):
            "The cart holds items this app cannot read: \(rows.prefix(3).joined(separator: ", ")). Reset the cart to continue."
        case .invalidProductPrice: "A product price is not a valid rupiah amount."
        case .invalidPromotion(let productID):
            "The promotion on product \(productID.rawValue) is not a valid rule, so the cart cannot be priced."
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

extension CartMutationResult {
    /// Why the mutation did not take, phrased for a screen: the storage failure, or the cart's own refusal.
    var failureMessage: String {
        switch self {
        case .failed(let error):
            return error.message
        case .answered(.rejected(let rejection, _)):
            return "The cart refused the change (\(rejection))."
        case .answered(.applied(_, _)), .answered(.duplicate(_, _)):
            return "The cart did not change."
        }
    }
}

/// What the cart needs from its single writer when a phone sends a command: apply it and answer with the message
/// the phone expects. `CartManager` is the real one; the server never applies commands itself.
@MainActor
protocol CartCommandHandling: AnyObject {
    /// Applies one phone command, keeping the id and `expectedRevision` it carried, and answers with the outcome
    /// and the cart as it stands afterwards.
    func applyPhoneCommand(_ command: CartCommand) -> CartCommandResultMessage
}

/// What the cart publishes a snapshot to after every applied command. `CartServer` is the real one; the
/// service only needs the one method, which keeps it free of the transport.
@MainActor
protocol CartSnapshotPublishing: AnyObject {
    func sendSnapshot(_ snapshot: CartSnapshot)
}

/// What the cart reads its current state from when a phone establishes: the phone is sent the cart immediately
/// instead of waiting for the next change. `CartManager` is the real one.
@MainActor
protocol CartSnapshotSource: AnyObject {
    /// The cart right now, or nil when it cannot be read.
    func currentSnapshot() -> CartSnapshot?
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
    /// Receipts kept in memory, and reloaded at start. The bound is the real limit of duplicate protection: past
    /// this many applied commands the oldest receipt is forgotten, so a retry of that command is judged as a new
    /// one and is refused as `staleRevision` while the cart has moved on. Raising it buys a longer idempotency
    /// window, not a guarantee.
    private static let journalCapacity = 256
    /// The largest price that still rounds into `Int` safely, in whole rupiah.
    private static let maximumProductPrice: Double = 1_000_000_000_000_000

    private let context: ModelContext
    private let sessionID: UUID
    /// Set only for problems a human has to decide about: legacy rows that cannot be represented as a cart. Every
    /// command and every snapshot read then fails with this reason instead of showing a cart the cart does not
    /// have. Transient storage failures are never cached here, because they clear on the next attempt.
    private var blockedReason: CartCommandServiceError?
    /// True until the rows that predate persisted lines have been adopted. A transient failure leaves this set, so
    /// the next read or command tries again instead of leaving the cart unusable after storage recovers.
    private var needsLegacyAdoption = true

    /// Where a snapshot goes after each applied command. `ContentView` points this at the phone server; with no
    /// publisher, or no peer connected, publishing is a no-op.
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

    /// Applies one change the cart asked for itself: a fresh command id and the authoritative cart's revision, so
    /// a change the cart starts can never be stale.
    ///
    /// `.answered(.applied)` means the lines, the revision and the receipt are saved. `.answered(.rejected)`
    /// and `.answered(.duplicate)` mean nothing was written. `.failed` means nothing was written *and* the
    /// cart could not be read or saved; the stored cart still reads as it did before the command.
    @discardableResult
    func apply(_ kind: CartCommandKind) -> CartMutationResult {
        apply(kind, as: nil)
    }

    /// Applies a command that arrived from the phone, keeping the id and the `expectedRevision` it carried: a
    /// command the cart already journalled is answered with its original receipt instead of applying twice.
    @discardableResult
    func apply(_ command: CartCommand) -> CartMutationResult {
        apply(command.kind, as: command)
    }

    /// Applies one phone command and answers with the wire message the phone expects. A cart the cart cannot read or
    /// write answers `.unavailable` instead of a made-up snapshot, because the phone is better off keeping what it
    /// has shown than showing a cart the cart does not have.
    func applyPhoneCommand(_ command: CartCommand) -> CartCommandResultMessage {
        // A remote command is a phone request whatever its payload claims: trusting the sender's source
        // would let the phone record a cart change as camera-verified in the provenance table.
        let command = command.markedAsPhoneRequest()
        guard case .answered(let result) = apply(command), let snapshot = try? snapshot() else {
            return CartCommandResultMessage(commandID: command.id, outcome: .unavailable, snapshot: nil)
        }
        return CartCommandResultMessage(commandID: command.id, result: result, snapshot: snapshot)
    }

    /// The one place a command is judged and, when it applies, written. `command` is the caller's command when the
    /// caller brought one, and nil when the cart builds its own from the cart it just loaded.
    @discardableResult
    private func apply(_ kind: CartCommandKind, as command: CartCommand?) -> CartMutationResult {
        do {
            try prepare()
        } catch let error as CartCommandServiceError {
            return .failed(error)
        } catch {
            return .failed(.readFailed(error))
        }

        let loaded: LoadedCart
        do {
            loaded = try load()
        } catch let error as CartCommandServiceError {
            return .failed(error)
        } catch {
            return .failed(.readFailed(error))
        }

        var processor = CartCommandProcessor(catalog: loaded.catalog, journal: loaded.journal)
        let appliedCommand = command ?? CartCommand(expectedRevision: loaded.cart.revision, kind: kind)
        let result = processor.apply(appliedCommand, to: loaded.cart)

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

        publisher?.sendSnapshot(
            snapshotOutcome(of: cart, catalog: loaded.catalog, policy: loaded.policy).snapshot
        )
        return .answered(result)
    }

    // MARK: - Reads

    /// The persisted cart as the phone sees it: lines in first-added order, the revision they belong to, and what the
    /// cart costs.
    ///
    /// Throws when the cart cannot be read or must not be commanded, because an empty answer would be
    /// indistinguishable from an empty cart and a caller that clears the cart line by line would report success on
    /// nothing while the rows it could not read are still there.
    func snapshot() throws -> CartSnapshot {
        try snapshotOutcome().snapshot
    }

    /// The same snapshot plus the reason it may carry no pricing, for the cart's own screens: a total that could not
    /// be computed is explained instead of silently missing. The phone is sent the snapshot alone, since a total it
    /// cannot show is already visible as absent.
    func snapshotOutcome() throws -> SnapshotOutcome {
        try prepare()
        return snapshotOutcome(for: try loadCart())
    }

    /// The snapshot for a cart the caller already holds. Every command answer carries the cart it produced, so this
    /// is how the cart's screens price the cart they just changed without reading it back.
    ///
    /// Pricing is derived here, on demand, from the stored catalog and the promotions it declares: nothing about a
    /// price is stored. A cart that cannot be priced keeps its lines and revision, so shopping continues and the
    /// screen says the total is unavailable.
    func snapshotOutcome(for cart: Cart) -> SnapshotOutcome {
        let catalog: Catalog
        do {
            catalog = try Self.loadCatalog(in: context)
        } catch let error as CartCommandServiceError {
            return unpricedSnapshot(of: cart, reason: error.message)
        } catch {
            return unpricedSnapshot(of: cart, reason: CartCommandServiceError.catalogUnavailable(error).message)
        }
        return snapshotOutcome(of: cart, catalog: catalog, policy: Self.loadPricingPolicy(in: context))
    }

    /// A snapshot for a cart whose catalog and promotions are already in hand, when the caller has them.
    private func snapshotOutcome(
        of cart: Cart,
        catalog: Catalog,
        policy: Result<PricingPolicy, CartCommandServiceError>
    ) -> SnapshotOutcome {
        switch priceCart(cart, catalog: catalog, policy: policy) {
        case .success(let pricing):
            return SnapshotOutcome(
                snapshot: CartSnapshot(
                    sessionID: sessionID,
                    revision: cart.revision,
                    cart: cart.lines.map { CartSnapshotLine(productID: $0.productID.rawValue, quantity: $0.quantity) },
                    pricing: pricing
                ),
                promoHints: promoHints(of: cart, catalog: catalog, policy: policy),
                pricingFailure: nil
            )
        case .failure(let failure):
            return unpricedSnapshot(of: cart, reason: failure.message)
        }
    }

    /// The promotions the cart is one step from, largest saving first, or none when the cart cannot be projected.
    ///
    /// Hints are advice on top of the totals, so a cart that priced but whose projected quantity does not fit in
    /// `Int` shows no hint instead of failing the snapshot it already has. Called only where the cart priced, so the
    /// catalog and policy are known to be readable.
    private func promoHints(
        of cart: Cart,
        catalog: Catalog,
        policy: Result<PricingPolicy, CartCommandServiceError>
    ) -> [PromoHint] {
        guard let policy = try? policy.get() else { return [] }
        return (try? SharedLogic.promoHints(for: cart, catalog: catalog, policy: policy)) ?? []
    }

    /// The cart as told to the phone, without pricing, and the reason there is none.
    private func unpricedSnapshot(of cart: Cart, reason: String) -> SnapshotOutcome {
        SnapshotOutcome(
            snapshot: CartSnapshot(
                sessionID: sessionID,
                revision: cart.revision,
                cart: cart.lines.map { CartSnapshotLine(productID: $0.productID.rawValue, quantity: $0.quantity) }
            ),
            promoHints: [],
            pricingFailure: reason
        )
    }

    // MARK: - Pricing

    /// The cart priced, or the reason it could not be. Both failure kinds land here: a promotion set the app refuses
    /// to map, and a cart the pricing module refuses (`unknownProduct`, `arithmeticOverflow`). Neither stops the
    /// cart, because the lines are still the authority on what is in it.
    private func priceCart(
        _ cart: Cart,
        catalog: Catalog,
        policy: Result<PricingPolicy, CartCommandServiceError>
    ) -> Result<CartPricing, PricingFailure> {
        do {
            return .success(try price(cart, catalog: catalog, policy: try policy.get()))
        } catch let error as CartCommandServiceError {
            return .failure(PricingFailure(message: error.message))
        } catch {
            return .failure(PricingFailure(message: Self.pricingFailureMessage(for: error)))
        }
    }

    /// Why the pricing module refused a cart, phrased for the cart screen.
    private static func pricingFailureMessage(for error: Error) -> String {
        guard let pricingError = error as? PricingError else {
            return (error as? CartCommandServiceError)?.message ?? "The cart could not be priced."
        }
        switch pricingError {
        case .unknownProduct:
            return "An item in the cart is not in the catalog, so the total is unavailable."
        case .arithmeticOverflow:
            return "The cart total is too large to show."
        case .discountExceedsSubtotal:
            return "A promotion discounts more than its item costs, so the total is unavailable."
        case .negativeLineAmount:
            return "A cart line holds a negative amount, so the total is unavailable."
        case .invalidPolicy:
            return "The cart's promotions are not valid, so the total is unavailable."
        case .lineTotalMismatch:
            return "A cart line's stored total does not match its amounts, so the total is unavailable."
        }
    }

    /// Brings the stored cart up to date before a command or a read. There is nothing to do once the rows that
    /// predate persisted lines have been adopted, so success also stops the work being attempted again.
    ///
    /// A semantic failure is kept in `blockedReason`, because the same rows would fail the same way and only a
    /// human can decide what to do with them. A transient failure is returned for this call only and tried again
    /// next time.
    private func prepare() throws {
        if let blockedReason { throw blockedReason }
        guard needsLegacyAdoption else { return }
        do {
            try adoptLegacyCartRows()
            needsLegacyAdoption = false
        } catch let error as CartCommandServiceError {
            if case .legacyCartUnreadable = error {
                blockedReason = error
                needsLegacyAdoption = false
            }
            throw error
        }
    }

    /// One-time adoption of a cart that predates persisted lines: the view rows become cart lines, in the order
    /// they were added, so the first command does not replace a real cart with only what it just touched.
    ///
    /// The rows are turned into a candidate cart exactly as stored and validated by the domain before anything is
    /// written. Nothing is clamped, dropped or inserted piecemeal: a cart the domain refuses leaves the rows
    /// untouched and names them.
    private func adoptLegacyCartRows() throws {
        guard let session = try fetchActiveSession() else { throw CartCommandServiceError.missingSession }

        let activeSessionID = sessionID
        let lines: [PersistedCartLine]
        let rows: [GroceryItem]
        do {
            lines = try context.fetch(FetchDescriptor<PersistedCartLine>(predicate: #Predicate { $0.sessionID == activeSessionID }))
            rows = try context.fetch(FetchDescriptor<GroceryItem>(sortBy: [SortDescriptor(\.dateAdded, order: .forward)]))
        } catch {
            throw CartCommandServiceError.readFailed(error)
        }
        // Lines are the authority: with any present there is nothing to adopt.
        guard lines.isEmpty, !rows.isEmpty else { return }

        let catalog: Catalog
        do {
            catalog = try Self.loadCatalog(in: context)
        } catch let error as CartCommandServiceError {
            throw error
        } catch {
            throw CartCommandServiceError.catalogUnavailable(error)
        }

        var candidate: [CartLine] = []
        var labelByProductID: [ProductID: String] = [:]
        var unrepresentable: [String] = []
        for row in rows {
            let label = row.barcode ?? row.name
            guard let barcode = row.barcode, catalog.product(for: ProductID(barcode)) != nil else {
                unrepresentable.append(label)
                continue
            }
            // A row that claims less than one unit cannot be a line, and raising it would be an edit of a real
            // cart, so it is named instead.
            guard row.quantity >= CartCommandProcessor.quantityRange.lowerBound else {
                unrepresentable.append(label)
                continue
            }
            let productID = ProductID(barcode)
            candidate.append(CartLine(productID: productID, quantity: row.quantity))
            labelByProductID[productID] = label
        }
        guard unrepresentable.isEmpty else {
            throw CartCommandServiceError.legacyCartUnreadable(rows: unrepresentable)
        }

        do {
            _ = try Cart(lines: candidate, revision: UInt64(max(session.revision, 0)))
        } catch let validation as CartValidationError {
            throw CartCommandServiceError.legacyCartUnreadable(
                rows: Self.rowsRefusedBy(validation, rows: rows, labelByProductID: labelByProductID)
            )
        }

        // Validated: only now is anything written, so a refused cart cannot leave a partial one behind.
        for (position, line) in candidate.enumerated() {
            context.insert(PersistedCartLine(
                productID: line.productID.rawValue,
                sessionID: activeSessionID,
                quantity: line.quantity,
                position: position
            ))
        }
        session.updatedAt = Date()
        do {
            try context.save()
        } catch {
            context.rollback()
            throw CartCommandServiceError.saveFailed(error)
        }
    }

    /// The rows a validation failure is about, named the way the cart shows them.
    private static func rowsRefusedBy(
        _ error: CartValidationError,
        rows: [GroceryItem],
        labelByProductID: [ProductID: String]
    ) -> [String] {
        switch error {
        case .duplicateProductID(let productID), .quantityOutOfRange(let productID, _):
            return [labelByProductID[productID] ?? productID.rawValue]
        case .tooManyLines:
            return rows.dropFirst(CartCommandProcessor.maximumDistinctLines).map { $0.barcode ?? $0.name }
        }
    }

    private struct LoadedCart {
        let cart: Cart
        let catalog: Catalog
        /// The promotions the catalog declares, or why they could not be read. A refused policy costs the totals,
        /// never the command.
        let policy: Result<PricingPolicy, CartCommandServiceError>
        let journal: CartCommandJournal
    }

    private func load() throws -> LoadedCart {
        let cart = try loadCart()
        let catalog: Catalog
        do {
            catalog = try Self.loadCatalog(in: context)
        } catch let error as CartCommandServiceError {
            throw error
        } catch {
            throw CartCommandServiceError.catalogUnavailable(error)
        }
        let journal: CartCommandJournal
        do {
            journal = try loadJournal()
        } catch {
            throw CartCommandServiceError.readFailed(error)
        }
        return LoadedCart(
            cart: cart,
            catalog: catalog,
            policy: Self.loadPricingPolicy(in: context),
            journal: journal
        )
    }

    private func loadCart() throws -> Cart {
        guard let session = try fetchActiveSession() else { throw CartCommandServiceError.missingSession }
        let lines: [PersistedCartLine]
        do {
            lines = try loadLines()
        } catch {
            throw CartCommandServiceError.readFailed(error)
        }
        do {
            return try Cart(
                lines: lines.map { CartLine(productID: ProductID($0.productID), quantity: $0.quantity) },
                revision: UInt64(max(session.revision, 0))
            )
        } catch {
            // Stored lines the domain refuses (duplicates, a quantity out of range) mean the cart itself is
            // broken, so every command fails visibly instead of working from a half-valid cart.
            throw CartCommandServiceError.readFailed(error)
        }
    }

    /// The product table as a domain catalog. `ProductDefinition.price` is a `Double` but prices are whole
    /// rupiah (the catalog has no subunit), so each price is checked to be finite and in range and then rounded
    /// to the nearest rupiah. `Int(_:)` traps on a non-finite or out-of-range value, which is why the check comes
    /// first.
    private static func loadCatalog(in context: ModelContext) throws -> Catalog {
        let products = try context.fetch(FetchDescriptor<ProductDefinition>())
        return try Catalog(products: products.map { product in
            let productID = ProductID(product.barcode)
            let rounded = product.price.rounded()
            guard rounded.isFinite, abs(rounded) <= maximumProductPrice else {
                throw CartCommandServiceError.invalidProductPrice(productID: productID, price: product.price)
            }
            return CatalogProduct(
                productID: productID,
                displayName: product.name,
                unitPrice: Money(amount: Int(rounded))
            )
        })
    }

    /// The promotions the product rows declare, as `PricingPolicy` rules.
    ///
    /// This is the one place a storage column becomes a `PricingRule`, and the product's barcode is its product id:
    /// `promoBuyQuantity` and `promoDiscountPercent` together describe a "buy N, get X% off" rule. Both columns or
    /// neither: one column alone describes no promotion, so it contributes no rule and is not an error either.
    ///
    /// A pair the pricing module refuses (a threshold below 2, a percent that is not a whole 1...90) is reported
    /// instead of skipped, because dropping the rule would charge the shopper more than the shelf promised.
    private static func loadPricingPolicy(in context: ModelContext) -> Result<PricingPolicy, CartCommandServiceError> {
        do {
            let products = try context.fetch(FetchDescriptor<ProductDefinition>())
            var rules: [PricingRule] = []
            for product in products {
                guard let rule = try pricingRule(for: product) else { continue }
                rules.append(rule)
            }
            return .success(try PricingPolicy(rules: rules))
        } catch let error as CartCommandServiceError {
            return .failure(error)
        } catch {
            // Two products on one rule target means a barcode the catalog refuses as well, so the catalog is the
            // thing that cannot be read.
            return .failure(.catalogUnavailable(error))
        }
    }

    /// The rule one product declares, or nil when it declares no promotion. Throws when it declares a pair the
    /// pricing module will not accept.
    private static func pricingRule(for product: ProductDefinition) throws -> PricingRule? {
        guard let buyQuantity = product.promoBuyQuantity, let percent = product.promoDiscountPercent else {
            // Both columns or neither: half a promotion is not a promotion.
            return nil
        }
        let productID = ProductID(product.barcode)
        // Rupiah has no subunit, so a percent that is not a whole number is a rule this app cannot express. The
        // range check is what makes the conversion to `Int` safe; whether the value is a usable percent is the
        // module's question, answered by `PricingPolicy` below.
        guard percent.isFinite, percent == percent.rounded(), (0...100).contains(percent) else {
            throw CartCommandServiceError.invalidPromotion(productID: productID)
        }
        let rule = PricingRule.buyQuantityPercentOff(
            productID: productID,
            minimumQuantity: buyQuantity,
            percentOff: Int(percent)
        )
        do {
            _ = try PricingPolicy(rules: [rule])
        } catch {
            throw CartCommandServiceError.invalidPromotion(productID: productID)
        }
        return rule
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

extension CartCommandService {
    /// A snapshot and, when it carries no pricing, why. The cart's screens show the reason where a total would go;
    /// the phone is only ever sent the snapshot.
    struct SnapshotOutcome {
        let snapshot: CartSnapshot
        /// Promotions the cart is one step short of, largest saving first. Advice for the cart's own screens, so it
        /// stays off the wire: the phone is sent the snapshot alone.
        let promoHints: [PromoHint]
        /// Why `snapshot.pricing` is nil for a cart that holds lines, or nil when the cart priced.
        let pricingFailure: String?
    }

    /// Why a cart has no pricing, phrased for the cart screen. Not an `Error` a caller handles: it is the explanation
    /// that travels with a snapshot which already degraded to lines and revision.
    struct PricingFailure: Error {
        let message: String
    }
}

extension CartCommand {
    /// The wire cannot be trusted about where a command came from. Marking remote commands keeps the
    /// provenance table honest: a phone request is never credited to the camera.
    func markedAsPhoneRequest() -> CartCommand {
        let marked: CartCommandKind
        switch kind {
        case let .add(productID, quantity, _):
            marked = .add(productID: productID, quantity: quantity, source: .phoneRequest)
        case let .remove(productID, quantity, _):
            marked = .remove(productID: productID, quantity: quantity, source: .phoneRequest)
        }
        return CartCommand(id: id, expectedRevision: expectedRevision, kind: marked)
    }
}
