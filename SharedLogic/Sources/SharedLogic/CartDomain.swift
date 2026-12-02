import Foundation

/// The cart domain core: every rule that decides whether a cart changes lives in this file, so views and
/// network callbacks read carts and commands but never mutate them. Nothing here touches storage,
/// networking, UI or crypto; that wiring happens outside, and only through `CartCommandProcessor`.

// MARK: - Identity

/// Stable identifier for a catalog product: the barcode the scanner reads, or the SKU of a manual entry.
/// Encoded as the bare string so a product id reads the same on the wire as it does in a barcode.
public struct ProductID: Hashable, Codable, Sendable {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

// MARK: - Money

/// A whole-rupiah amount. Money is integer minor units everywhere in the domain, never `Double`:
/// rupiah has no subunit in circulation, so one unit is one rupiah. Arithmetic is overflow-checked
/// and reports `CartCommandRejection.arithmeticOverflow` instead of wrapping.
public struct Money: Hashable, Codable, Sendable {
    /// ISO 4217 code for every amount in the domain. Encoded as the bare minor-unit integer.
    public static let currencyCode = "IDR"
    public static let zero = Money(amount: 0)

    public let amount: Int

    public init(amount: Int) {
        self.amount = amount
    }

    public init(from decoder: any Decoder) throws {
        amount = try decoder.singleValueContainer().decode(Int.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(amount)
    }

    public func adding(_ other: Money) throws -> Money {
        let (sum, overflowed) = amount.addingReportingOverflow(other.amount)
        guard !overflowed else { throw CartCommandRejection.arithmeticOverflow }
        return Money(amount: sum)
    }

    /// Multiplies by a unit count. Cart lines always hold at least one unit, so a negative count is a
    /// caller bug rather than a discount, and is refused as out of range.
    public func multiplied(by units: Int) throws -> Money {
        guard units >= 0 else { throw CartCommandRejection.quantityOutOfRange }
        let (product, overflowed) = amount.multipliedReportingOverflow(by: units)
        guard !overflowed else { throw CartCommandRejection.arithmeticOverflow }
        return Money(amount: product)
    }
}

// MARK: - Catalog

/// What the cart may sell: one entry per product id, priced once.
public struct CatalogProduct: Codable, Equatable, Sendable {
    public let productID: ProductID
    public let displayName: String
    public let unitPrice: Money

    public init(productID: ProductID, displayName: String, unitPrice: Money) {
        self.productID = productID
        self.displayName = displayName
        self.unitPrice = unitPrice
    }
}

public enum CatalogError: Error, Equatable, Sendable {
    /// Two products claimed the same id. Overwriting would price a scanned line by whichever entry came
    /// last, so a duplicated catalog is refused outright.
    case duplicateProductID(ProductID)
}

/// Lookup table for prices and names. Build it once per catalog snapshot with `try Catalog(products:)`.
public struct Catalog: Sendable {
    private let productsByID: [ProductID: CatalogProduct]

    /// Throws `CatalogError.duplicateProductID` when two entries share an id.
    public init(products: [CatalogProduct]) throws {
        var indexed: [ProductID: CatalogProduct] = [:]
        indexed.reserveCapacity(products.count)
        for product in products {
            guard indexed[product.productID] == nil else {
                throw CatalogError.duplicateProductID(product.productID)
            }
            indexed[product.productID] = product
        }
        productsByID = indexed
    }

    public func product(for productID: ProductID) -> CatalogProduct? {
        productsByID[productID]
    }
}

// MARK: - Cart

/// A cart state the domain refuses to hold. `Cart` validates on construction and on decode, so a cart that
/// exists is always one the processor could have produced.
public enum CartValidationError: Error, Equatable, Sendable {
    /// Two lines claim the same product. Totals and quantities would then depend on which line is read first.
    case duplicateProductID(ProductID)
    /// A line outside `CartCommandProcessor.quantityRange`.
    case quantityOutOfRange(ProductID, Int)
    /// More lines than `CartCommandProcessor.maximumDistinctLines`.
    case tooManyLines(Int)
}

/// One product's units in the cart. The initializer raises a count below one, so an empty line cannot be built by
/// accident, and the decoder refuses anything outside `CartCommandProcessor.quantityRange` instead of clamping it.
/// A count above `CartCommandProcessor.maximumLineQuantity` never reaches the cart: `Cart` refuses such a line.
public struct CartLine: Codable, Equatable, Sendable {
    public let productID: ProductID
    public let quantity: Int

    public init(productID: ProductID, quantity: Int) {
        self.productID = productID
        self.quantity = max(1, quantity)
    }

    /// Refuses a quantity outside `CartCommandProcessor.quantityRange` instead of clamping it, so a stored cart
    /// that could never have been produced fails to decode rather than being silently edited.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let productID = try container.decode(ProductID.self, forKey: .productID)
        let quantity = try container.decode(Int.self, forKey: .quantity)
        guard CartCommandProcessor.quantityRange.contains(quantity) else {
            throw CartValidationError.quantityOutOfRange(productID, quantity)
        }
        self.productID = productID
        self.quantity = quantity
    }
}

/// The cart's contents plus the revision that commands must expect.
///
/// `lines` keep the order products were first added: adding a product that is already present keeps its
/// position, removing its last unit drops the line, and adding it again appends it to the end.
/// `revision` counts applied commands only; rejected and retried commands leave it untouched.
public struct Cart: Codable, Equatable, Sendable {
    public let lines: [CartLine]
    public let revision: UInt64

    /// Throws `CartValidationError` when `lines` break the invariants the processor relies on.
    public init(lines: [CartLine] = [], revision: UInt64 = 0) throws {
        var seen: Set<ProductID> = []
        seen.reserveCapacity(lines.count)
        for line in lines {
            guard CartCommandProcessor.quantityRange.contains(line.quantity) else {
                throw CartValidationError.quantityOutOfRange(line.productID, line.quantity)
            }
            guard seen.insert(line.productID).inserted else {
                throw CartValidationError.duplicateProductID(line.productID)
            }
        }
        guard lines.count <= CartCommandProcessor.maximumDistinctLines else {
            throw CartValidationError.tooManyLines(lines.count)
        }
        self.lines = lines
        self.revision = revision
    }

    /// Answers a cart built by the processor from lines it has already range-checked, deduplicated and capped.
    /// Only `CartCommandProcessor` may use this: everywhere else the throwing initializer is required.
    fileprivate init(validatedLines lines: [CartLine], revision: UInt64) {
        self.lines = lines
        self.revision = revision
    }

    /// A decoded cart is untrusted input, so decoding runs the same validation as the initializer instead of
    /// accepting whatever the store or the wire held.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            lines: container.decode([CartLine].self, forKey: .lines),
            revision: container.decode(UInt64.self, forKey: .revision)
        )
    }

    /// Sums every line at its catalog price. Throws `.unknownProduct` when a line has left the catalog
    /// and `.arithmeticOverflow` when the total does not fit in `Int`.
    public func total(in catalog: Catalog) throws -> Money {
        var total = Money.zero
        for line in lines {
            guard let product = catalog.product(for: line.productID) else {
                throw CartCommandRejection.unknownProduct
            }
            total = try total.adding(try product.unitPrice.multiplied(by: line.quantity))
        }
        return total
    }

    /// Units of `productID` in the cart, or zero when the cart does not hold it.
    public func quantity(of productID: ProductID) -> Int {
        lines.first { $0.productID == productID }?.quantity ?? 0
    }
}

// MARK: - Commands

/// Where a command came from. It travels with the command and is copied into the receipt, so the
/// outcome always remembers whether a scan, a correction or the phone asked for the change.
public enum CartCommandSource: String, Codable, Equatable, Sendable {
    case barcodeScan
    case manualCorrection
    case phoneRequest
}

public enum CartCommandKind: Codable, Equatable, Sendable {
    case add(productID: ProductID, quantity: Int, source: CartCommandSource)
    case remove(productID: ProductID, quantity: Int, source: CartCommandSource)
}

/// One request to change the cart. `id` makes the request idempotent: the same command may be sent again
/// after a dropped reply and still be answered once. `expectedRevision` is the cart revision the caller
/// believes it is editing, which is how a stale sender is refused instead of clobbering newer changes.
public struct CartCommand: Codable, Equatable, Sendable {
    public let id: UUID
    public let expectedRevision: UInt64
    public let kind: CartCommandKind

    public init(id: UUID = UUID(), expectedRevision: UInt64, kind: CartCommandKind) {
        self.id = id
        self.expectedRevision = expectedRevision
        self.kind = kind
    }

    public var source: CartCommandSource {
        switch kind {
        case let .add(_, _, source), let .remove(_, _, source):
            return source
        }
    }
}

/// Every way a command can be refused. Rejections are returned as values, not thrown, so a caller can
/// show them and log them without a `do`/`catch` around ordinary cart traffic.
public enum CartCommandRejection: Error, Equatable, Sendable {
    /// The product id is not in the catalog.
    case unknownProduct
    /// A command quantity outside 1...99.
    case quantityOutOfRange
    /// The line would hold more than 99 units after the command.
    case quantityExceedsLimit
    /// The removal is larger than the units present.
    case wouldGoNegative
    /// `expectedRevision` does not match the cart. Carries the revision the cart is actually on.
    case staleRevision(current: UInt64)
    /// This command id was already applied to a different command.
    case duplicateIDWithDifferentContent
    /// The cart already holds the maximum number of distinct lines.
    case cartFull
    /// Money or revision arithmetic would overflow. Nothing wrapped.
    case arithmeticOverflow
}

// MARK: - Outcomes

/// The answer to one command, kept by the journal so a retry can be answered without recomputing.
///
/// `appliedLines` and `removedLines` are the deltas the command caused: each entry names a product and
/// how many units were added or taken off. The resulting cart is the authority on final quantities.
public struct CartCommandReceipt: Codable, Equatable, Sendable {
    public let commandID: UUID
    /// The command exactly as applied. Storing it is what lets a retry with the same id be told apart
    /// from a different command that reuses an id.
    public let command: CartCommand
    public let appliedLines: [CartLine]
    public let removedLines: [CartLine]
    /// The cart as it stood after this command.
    public let cart: Cart

    public init(command: CartCommand, appliedLines: [CartLine], removedLines: [CartLine], cart: Cart) {
        self.commandID = command.id
        self.command = command
        self.appliedLines = appliedLines
        self.removedLines = removedLines
        self.cart = cart
    }

    /// Revision this command produced. Derived from the stored cart so the two can never disagree.
    public var appliedRevision: UInt64 {
        cart.revision
    }

    /// Provenance of the command, carried into the outcome.
    public var source: CartCommandSource {
        command.source
    }
}

/// What became of a command. `.duplicate` and `.applied` both carry the receipt and the cart as it is
/// now, so a retrying caller treats them the same way; only the revision changed by then.
public enum CartCommandResult: Equatable, Sendable {
    case applied(cart: Cart, receipt: CartCommandReceipt)
    case duplicate(cart: Cart, receipt: CartCommandReceipt)
    case rejected(CartCommandRejection, cart: Cart)
}

// MARK: - Journal

/// Remembers receipts by command id so a retried command returns its original answer instead of applying
/// twice. The journal is bounded: recording past `maximumEntries` evicts the oldest receipt, and an
/// evicted command is no longer recognised as a duplicate.
///
/// The app layer persists these receipts so duplicate protection survives a relaunch; persistence is
/// deliberately not part of this type.
///
/// The eviction boundary is real, not theoretical: once a receipt is evicted its command id is unknown again,
/// so a retry of that command is judged as a fresh command. It is then refused as `staleRevision` while the
/// cart has moved on, and applies a second time only if the caller re-sends it with the cart's current
/// revision. Duplicate protection therefore lasts exactly as long as the journal remembers the receipt.
public struct CartCommandJournal: Sendable {
    public let maximumEntries: Int

    private var insertionOrder: [UUID] = []
    private var receiptsByCommandID: [UUID: CartCommandReceipt] = [:]

    public init(maximumEntries: Int = 256) {
        self.maximumEntries = max(1, maximumEntries)
    }

    /// Receipts currently held. Always at most `maximumEntries`.
    public var count: Int {
        receiptsByCommandID.count
    }

    public func receipt(for commandID: UUID) -> CartCommandReceipt? {
        receiptsByCommandID[commandID]
    }

    /// Stores `receipt`, replacing any earlier receipt for the same command id. Recording past
    /// `maximumEntries` evicts the oldest receipt first so memory cannot grow with traffic.
    public mutating func record(_ receipt: CartCommandReceipt) {
        let commandID = receipt.commandID
        if receiptsByCommandID[commandID] != nil {
            insertionOrder.removeAll { $0 == commandID }
        } else if receiptsByCommandID.count >= maximumEntries, let oldest = insertionOrder.first {
            insertionOrder.removeFirst()
            receiptsByCommandID[oldest] = nil
        }
        receiptsByCommandID[commandID] = receipt
        insertionOrder.append(commandID)
    }
}

// MARK: - Processor

/// Applies cart commands. Keep one instance per cart session: it owns the journal that makes retries safe.
///
/// - `evaluate` is the pure rule set: same command, cart, catalog and journal always give the same result.
/// - `apply` is `evaluate` plus journalling, for callers that hold the processor.
///
/// Both require a validated `Cart`: one built or decoded through `Cart` itself, which refuses duplicate
/// product ids, quantities outside `quantityRange` and carts over `maximumDistinctLines`. The rules below trust
/// those invariants instead of re-checking them on every command.
///
/// Checks run in this order, and the first failure answers the command:
/// 1. known command id (a retry gets its original answer even though the revision has since moved),
/// 2. `expectedRevision` against `cart.revision`,
/// 3. command content (quantity, catalog membership, line cap, line limit).
public struct CartCommandProcessor: Sendable {
    /// A command may ask for 1...99 units.
    public static let quantityRange = 1...99
    /// A line may hold at most 99 units. Also the cap a validated cart line must respect.
    public static let maximumLineQuantity = 99
    /// A cart may hold at most 50 distinct lines. Also the cap a validated cart must respect.
    public static let maximumDistinctLines = 50

    public let catalog: Catalog
    public private(set) var journal: CartCommandJournal

    public init(catalog: Catalog, journal: CartCommandJournal = CartCommandJournal()) {
        self.catalog = catalog
        self.journal = journal
    }

    /// Applies `command` to `cart` and journals the receipt when the cart changed. Never returns a new
    /// cart without a receipt.
    ///
    /// `cart` must be a validated cart: the rules rely on there being no duplicate product, no line outside
    /// `quantityRange`, and no more than `maximumDistinctLines` lines before the command runs.
    public mutating func apply(_ command: CartCommand, to cart: Cart) -> CartCommandResult {
        let result = Self.evaluate(command, cart: cart, catalog: catalog, journal: journal)
        if case let .applied(_, receipt) = result {
            journal.record(receipt)
        }
        return result
    }

    public static func evaluate(
        _ command: CartCommand,
        cart: Cart,
        catalog: Catalog,
        journal: CartCommandJournal
    ) -> CartCommandResult {
        // `cart` is validated by construction, so the content checks below can assume its invariants.
        if let receipt = journal.receipt(for: command.id) {
            guard receipt.command == command else {
                return .rejected(.duplicateIDWithDifferentContent, cart: cart)
            }
            return .duplicate(cart: cart, receipt: receipt)
        }

        guard command.expectedRevision == cart.revision else {
            return .rejected(.staleRevision(current: cart.revision), cart: cart)
        }

        switch command.kind {
        case let .add(productID, quantity, _):
            return add(command, productID: productID, quantity: quantity, to: cart, catalog: catalog)
        case let .remove(productID, quantity, _):
            return remove(command, productID: productID, quantity: quantity, from: cart, catalog: catalog)
        }
    }

    private static func add(
        _ command: CartCommand,
        productID: ProductID,
        quantity: Int,
        to cart: Cart,
        catalog: Catalog
    ) -> CartCommandResult {
        guard quantityRange.contains(quantity) else {
            return .rejected(.quantityOutOfRange, cart: cart)
        }
        guard catalog.product(for: productID) != nil else {
            return .rejected(.unknownProduct, cart: cart)
        }

        let existingIndex = cart.lines.firstIndex { $0.productID == productID }
        let existingQuantity = existingIndex.map { cart.lines[$0].quantity } ?? 0
        // Reporting overflow instead of adding: a quantity that somehow slipped past the range check must be
        // refused, never allowed to trap the process.
        let (resultingQuantity, quantityOverflowed) = existingQuantity.addingReportingOverflow(quantity)
        guard !quantityOverflowed else {
            return .rejected(.arithmeticOverflow, cart: cart)
        }
        guard resultingQuantity <= maximumLineQuantity else {
            return .rejected(.quantityExceedsLimit, cart: cart)
        }
        guard existingIndex != nil || cart.lines.count < maximumDistinctLines else {
            return .rejected(.cartFull, cart: cart)
        }

        var lines = cart.lines
        if let existingIndex {
            lines[existingIndex] = CartLine(productID: productID, quantity: resultingQuantity)
        } else {
            lines.append(CartLine(productID: productID, quantity: quantity))
        }
        let added = [CartLine(productID: productID, quantity: quantity)]
        return finish(command, lines: lines, from: cart, catalog: catalog, applied: added, removed: [])
    }

    private static func remove(
        _ command: CartCommand,
        productID: ProductID,
        quantity: Int,
        from cart: Cart,
        catalog: Catalog
    ) -> CartCommandResult {
        guard quantityRange.contains(quantity) else {
            return .rejected(.quantityOutOfRange, cart: cart)
        }
        guard catalog.product(for: productID) != nil else {
            return .rejected(.unknownProduct, cart: cart)
        }
        guard
            let index = cart.lines.firstIndex(where: { $0.productID == productID }),
            cart.lines[index].quantity >= quantity
        else {
            return .rejected(.wouldGoNegative, cart: cart)
        }

        var lines = cart.lines
        let remaining = cart.lines[index].quantity - quantity
        if remaining == 0 {
            lines.remove(at: index)
        } else {
            lines[index] = CartLine(productID: productID, quantity: remaining)
        }
        let removed = [CartLine(productID: productID, quantity: quantity)]
        return finish(command, lines: lines, from: cart, catalog: catalog, applied: [], removed: removed)
    }

    /// Builds the next cart, its receipt, and refuses anything that could not have a valid total.
    private static func finish(
        _ command: CartCommand,
        lines: [CartLine],
        from cart: Cart,
        catalog: Catalog,
        applied: [CartLine],
        removed: [CartLine]
    ) -> CartCommandResult {
        let (nextRevision, revisionOverflowed) = cart.revision.addingReportingOverflow(1)
        guard !revisionOverflowed else {
            return .rejected(.arithmeticOverflow, cart: cart)
        }

        let nextCart = Cart(validatedLines: lines, revision: nextRevision)
        do {
            _ = try nextCart.total(in: catalog)
        } catch let rejection as CartCommandRejection {
            return .rejected(rejection, cart: cart)
        } catch {
            return .rejected(.arithmeticOverflow, cart: cart)
        }

        let receipt = CartCommandReceipt(
            command: command,
            appliedLines: applied,
            removedLines: removed,
            cart: nextCart
        )
        return .applied(cart: nextCart, receipt: receipt)
    }
}
