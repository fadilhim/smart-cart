import Foundation
import Testing
@testable import SharedLogic

private let indomie = ProductID("8998866200017")
private let aqua = ProductID("8993675000014")
private let missing = ProductID("0000000000000")

private func makeCatalog() throws -> Catalog {
    try Catalog(products: [
        CatalogProduct(productID: indomie, displayName: "Indomie Goreng", unitPrice: Money(amount: 3_500)),
        CatalogProduct(productID: aqua, displayName: "Aqua 600 ml", unitPrice: Money(amount: 4_000)),
    ])
}

private func add(_ productID: ProductID, _ quantity: Int, at revision: UInt64, source: CartCommandSource = .barcodeScan, id: UUID = UUID()) -> CartCommand {
    CartCommand(id: id, expectedRevision: revision, kind: .add(productID: productID, quantity: quantity, source: source))
}

private func remove(_ productID: ProductID, _ quantity: Int, at revision: UInt64, source: CartCommandSource = .phoneRequest, id: UUID = UUID()) -> CartCommand {
    CartCommand(id: id, expectedRevision: revision, kind: .remove(productID: productID, quantity: quantity, source: source))
}

private func appliedReceipt(_ result: CartCommandResult) -> CartCommandReceipt? {
    if case let .applied(_, receipt) = result { return receipt }
    return nil
}

@Test func catalogRejectsDuplicateProductIDs() throws {
    let product = CatalogProduct(productID: indomie, displayName: "Indomie", unitPrice: Money(amount: 3_500))
    #expect(throws: CatalogError.duplicateProductID(indomie)) {
        try Catalog(products: [product, product])
    }
}

@Test func totalSumsTwoLines() throws {
    let cart = try Cart(lines: [
        CartLine(productID: indomie, quantity: 2),
        CartLine(productID: aqua, quantity: 1),
    ])
    #expect(try cart.total(in: makeCatalog()) == Money(amount: 11_000))
}

@Test func totalRejectsProductMissingFromCatalog() throws {
    let cart = try Cart(lines: [CartLine(productID: missing, quantity: 1)])
    #expect(throws: CartCommandRejection.unknownProduct) { try cart.total(in: makeCatalog()) }
}

@Test func unknownProductIsRejectedWithoutTouchingTheCart() throws {
    let cart = try Cart(revision: 3)
    var processor = CartCommandProcessor(catalog: try makeCatalog())

    let added = processor.apply(add(missing, 1, at: 3), to: cart)
    #expect(added == .rejected(.unknownProduct, cart: cart))

    let removed = processor.apply(remove(missing, 1, at: 3), to: cart)
    #expect(removed == .rejected(.unknownProduct, cart: cart))
}

@Test func commandQuantityOutsideOneToNinetyNineIsRejected() throws {
    let cart = try Cart()
    var processor = CartCommandProcessor(catalog: try makeCatalog())

    #expect(processor.apply(add(indomie, 0, at: 0), to: cart) == .rejected(.quantityOutOfRange, cart: cart))
    #expect(processor.apply(add(indomie, 100, at: 0), to: cart) == .rejected(.quantityOutOfRange, cart: cart))
    #expect(processor.apply(remove(indomie, 0, at: 0), to: cart) == .rejected(.quantityOutOfRange, cart: cart))
    #expect(processor.apply(remove(indomie, 100, at: 0), to: cart) == .rejected(.quantityOutOfRange, cart: cart))
}

@Test func lineQuantityAboveNinetyNineIsRejected() throws {
    let cart = try Cart(lines: [CartLine(productID: indomie, quantity: 98)])
    var processor = CartCommandProcessor(catalog: try makeCatalog())

    #expect(processor.apply(add(indomie, 2, at: 0), to: cart) == .rejected(.quantityExceedsLimit, cart: cart))
}

@Test func lineQuantityMayReachNinetyNine() throws {
    let cart = try Cart(lines: [CartLine(productID: indomie, quantity: 98)])
    var processor = CartCommandProcessor(catalog: try makeCatalog())

    guard case let .applied(next, _) = processor.apply(add(indomie, 1, at: 0), to: cart) else {
        Issue.record("expected the ninety-ninth unit to be applied")
        return
    }
    #expect(next.quantity(of: indomie) == 99)
    #expect(next.revision == 1)
}

@Test func removingMoreThanPresentIsRejected() throws {
    let cart = try Cart(lines: [CartLine(productID: indomie, quantity: 2)])
    var processor = CartCommandProcessor(catalog: try makeCatalog())

    #expect(processor.apply(remove(indomie, 3, at: 0), to: cart) == .rejected(.wouldGoNegative, cart: cart))
    #expect(processor.apply(remove(aqua, 1, at: 0), to: cart) == .rejected(.wouldGoNegative, cart: cart))
}

@Test func fiftyFirstDistinctLineIsRejectedWhenCartIsFull() throws {
    let products = (0..<CartCommandProcessor.maximumDistinctLines + 1).map {
        CatalogProduct(productID: ProductID("sku-\($0)"), displayName: "Item \($0)", unitPrice: Money(amount: 1_000))
    }
    let fullCart = try Cart(
        lines: products.dropLast().map { CartLine(productID: $0.productID, quantity: 1) },
        revision: 7
    )
    var processor = CartCommandProcessor(catalog: try Catalog(products: products))

    let overflowing = processor.apply(add(products[50].productID, 1, at: 7), to: fullCart)
    #expect(overflowing == .rejected(.cartFull, cart: fullCart))

    // The same cart still accepts another unit of a product it already holds.
    guard case .applied = processor.apply(add(products[0].productID, 1, at: 7), to: fullCart) else {
        Issue.record("expected an existing line to accept another unit on a full cart")
        return
    }
}

@Test func staleRevisionIsRejectedWithoutMutating() throws {
    let cart = try Cart(lines: [CartLine(productID: indomie, quantity: 1)], revision: 4)
    var processor = CartCommandProcessor(catalog: try makeCatalog())

    let result = processor.apply(add(aqua, 1, at: 3), to: cart)
    #expect(result == .rejected(.staleRevision(current: 4), cart: cart))
    #expect(processor.journal.count == 0)
}

@Test func staleRevisionThenFreshRevisionRetryApplies() throws {
    let cart = try Cart(revision: 2)
    var processor = CartCommandProcessor(catalog: try makeCatalog())

    let stale = processor.apply(add(indomie, 2, at: 1), to: cart)
    #expect(stale == .rejected(.staleRevision(current: 2), cart: cart))

    guard case let .applied(next, receipt) = processor.apply(add(indomie, 2, at: 2), to: cart) else {
        Issue.record("expected the corrected retry to apply")
        return
    }
    #expect(next.quantity(of: indomie) == 2)
    #expect(receipt.appliedRevision == 3)
}

@Test func retryIsRecognisedBeforeTheRevisionCheck() throws {
    let cart = try Cart()
    var processor = CartCommandProcessor(catalog: try makeCatalog())

    let command = add(indomie, 1, at: 0)
    guard case let .applied(next, receipt) = processor.apply(command, to: cart) else {
        Issue.record("expected the first attempt to apply")
        return
    }

    // The command still expects revision 0 while the cart is now on 1: the journal answers first.
    let retry = processor.apply(command, to: next)
    #expect(retry == .duplicate(cart: next, receipt: receipt))
}

@Test func retryReturnsTheOriginalReceiptAndDoesNotMutate() throws {
    let cart = try Cart()
    var processor = CartCommandProcessor(catalog: try makeCatalog())

    let command = add(aqua, 3, at: 0)
    guard case let .applied(next, receipt) = processor.apply(command, to: cart) else {
        Issue.record("expected the first attempt to apply")
        return
    }

    let retry = processor.apply(command, to: next)
    #expect(retry == .duplicate(cart: next, receipt: receipt))
    #expect(processor.journal.count == 1)
}

@Test func reusingACommandIDWithDifferentContentIsRejected() throws {
    let cart = try Cart()
    var processor = CartCommandProcessor(catalog: try makeCatalog())

    let commandID = UUID()
    guard case let .applied(next, _) = processor.apply(add(indomie, 1, at: 0, id: commandID), to: cart) else {
        Issue.record("expected the first attempt to apply")
        return
    }

    let collision = processor.apply(add(indomie, 2, at: 1, id: commandID), to: next)
    #expect(collision == .rejected(.duplicateIDWithDifferentContent, cart: next))
}

@Test func appliedCommandAdvancesRevisionByOne() throws {
    let cart = try Cart(revision: 5)
    var processor = CartCommandProcessor(catalog: try makeCatalog())

    guard case let .applied(next, receipt) = processor.apply(add(indomie, 1, at: 5), to: cart) else {
        Issue.record("expected the command to apply")
        return
    }
    #expect(next.revision == 6)
    #expect(receipt.cart == next)
    #expect(receipt.appliedRevision == 6)
}

@Test func rejectedCommandLeavesRevisionAlone() throws {
    let cart = try Cart(lines: [CartLine(productID: indomie, quantity: 2)], revision: 9)
    var processor = CartCommandProcessor(catalog: try makeCatalog())

    let result = processor.apply(remove(indomie, 5, at: 9), to: cart)
    guard case let .rejected(_, unchanged) = result else {
        Issue.record("expected the removal to be rejected")
        return
    }
    #expect(unchanged == cart)
    #expect(unchanged.revision == 9)
}

@Test func totalOverflowIsRejectedInsteadOfWrapping() throws {
    let pricey = ProductID("pricey")
    let catalog = try Catalog(products: [
        CatalogProduct(productID: pricey, displayName: "Pallet", unitPrice: Money(amount: .max)),
    ])
    let cart = try Cart()
    var processor = CartCommandProcessor(catalog: catalog)

    #expect(throws: CartCommandRejection.arithmeticOverflow) {
        try Cart(lines: [CartLine(productID: pricey, quantity: 2)]).total(in: catalog)
    }
    #expect(processor.apply(add(pricey, 2, at: 0), to: cart) == .rejected(.arithmeticOverflow, cart: cart))
}

@Test func receiptCarriesEverythingARetryNeeds() throws {
    let cart = try Cart(lines: [CartLine(productID: indomie, quantity: 1)], revision: 2)
    var processor = CartCommandProcessor(catalog: try makeCatalog())

    let command = add(aqua, 2, at: 2, source: .phoneRequest)
    guard case let .applied(next, receipt) = processor.apply(command, to: cart) else {
        Issue.record("expected the command to apply")
        return
    }

    #expect(receipt.commandID == command.id)
    #expect(receipt.command == command)
    #expect(receipt.source == .phoneRequest)
    #expect(receipt.appliedLines == [CartLine(productID: aqua, quantity: 2)])
    #expect(receipt.removedLines.isEmpty)
    #expect(receipt.appliedRevision == 3)
    #expect(receipt.cart == next)
    #expect(processor.journal.receipt(for: command.id) == receipt)
}

@Test func hundredRetriesApplyExactlyOnce() throws {
    let cart = try Cart()
    var processor = CartCommandProcessor(catalog: try makeCatalog())

    let command = add(indomie, 2, at: 0)
    guard case let .applied(next, receipt) = processor.apply(command, to: cart) else {
        Issue.record("expected the first attempt to apply")
        return
    }
    #expect(next.quantity(of: indomie) == 2)
    #expect(next.revision == 1)

    let expected = CartCommandResult.duplicate(cart: next, receipt: receipt)
    let retries = (0..<99).map { _ in processor.apply(command, to: next) }
    #expect(retries.allSatisfy { $0 == expected })
    #expect(processor.journal.count == 1)
}

@Test func removingAndReaddingMovesTheLineToTheEnd() throws {
    var processor = CartCommandProcessor(catalog: try makeCatalog())

    guard case let .applied(one, _) = processor.apply(add(indomie, 1, at: 0), to: try Cart()) else {
        Issue.record("expected the first add to apply")
        return
    }
    guard case let .applied(two, _) = processor.apply(add(aqua, 1, at: 1), to: one) else {
        Issue.record("expected the second add to apply")
        return
    }
    guard case let .applied(three, _) = processor.apply(remove(indomie, 1, at: 2), to: two) else {
        Issue.record("expected the removal to apply")
        return
    }
    guard case let .applied(four, _) = processor.apply(add(indomie, 1, at: 3), to: three) else {
        Issue.record("expected the re-add to apply")
        return
    }

    #expect(three.lines.map(\.productID) == [aqua])
    #expect(four.lines.map(\.productID) == [aqua, indomie])
}

@Test func journalEvictsTheOldestReceiptAtItsBound() throws {
    var processor = CartCommandProcessor(catalog: try makeCatalog(), journal: CartCommandJournal(maximumEntries: 2))
    var cart = try Cart()
    var receipts: [CartCommandReceipt] = []

    for revision in 0..<3 {
        guard case let .applied(next, receipt) = processor.apply(add(indomie, 1, at: UInt64(revision)), to: cart) else {
            Issue.record("expected attempt \(revision) to apply")
            return
        }
        cart = next
        receipts.append(receipt)
    }

    #expect(processor.journal.count == 2)
    #expect(processor.journal.receipt(for: receipts[0].commandID) == nil)
    #expect(processor.journal.receipt(for: receipts[2].commandID) == receipts[2])
}

// MARK: - Untrusted input

@Test func cartInitializerRejectsDuplicateProductIDs() throws {
    let line = CartLine(productID: indomie, quantity: 1)
    #expect(throws: CartValidationError.duplicateProductID(indomie)) {
        try Cart(lines: [line, line])
    }
}

@Test func cartDecodingRejectsDuplicateProductIDs() throws {
    let json = #"{"lines":[{"productID":"\#(indomie.rawValue)","quantity":1},{"productID":"\#(indomie.rawValue)","quantity":2}],"revision":0}"#
    #expect(throws: CartValidationError.duplicateProductID(indomie)) {
        try JSONDecoder().decode(Cart.self, from: Data(json.utf8))
    }
}

@Test func cartDecodingRejectsAZeroQuantityLine() throws {
    let json = #"{"lines":[{"productID":"\#(aqua.rawValue)","quantity":0}],"revision":0}"#
    #expect(throws: CartValidationError.quantityOutOfRange(aqua, 0)) {
        try JSONDecoder().decode(Cart.self, from: Data(json.utf8))
    }
}

@Test func cartDecodingRejectsMoreLinesThanTheCartAllows() throws {
    let lines = (0...CartCommandProcessor.maximumDistinctLines).map { index in
        #"{"productID":"sku-\#(index)","quantity":1}"#
    }
    let json = #"{"lines":[\#(lines.joined(separator: ","))],"revision":0}"#
    #expect(throws: CartValidationError.tooManyLines(CartCommandProcessor.maximumDistinctLines + 1)) {
        try JSONDecoder().decode(Cart.self, from: Data(json.utf8))
    }
}

@Test func aValidCartStillRoundTripsThroughJSON() throws {
    let cart = try Cart(lines: [CartLine(productID: indomie, quantity: 2), CartLine(productID: aqua, quantity: 1)], revision: 7)
    let decoded = try JSONDecoder().decode(Cart.self, from: JSONEncoder().encode(cart))
    #expect(decoded == cart)
}

@Test func hugeCommandQuantityIsRejectedWithoutTrapping() throws {
    let cart = try Cart()
    var processor = CartCommandProcessor(catalog: try makeCatalog())
    #expect(processor.apply(add(indomie, Int.max, at: 0), to: cart) == .rejected(.quantityOutOfRange, cart: cart))
}

// MARK: - Journal eviction boundary

@Test func retryAfterJournalEvictionIsRejectedAsStale() throws {
    var processor = CartCommandProcessor(catalog: try makeCatalog(), journal: CartCommandJournal(maximumEntries: 1))
    let first = add(indomie, 1, at: 0)

    guard case let .applied(cart1, _) = processor.apply(first, to: try Cart()) else {
        Issue.record("expected the first command to apply")
        return
    }
    // The second command evicts the first receipt, so the first command id is unknown again.
    guard case let .applied(cart2, _) = processor.apply(add(aqua, 1, at: 1), to: cart1) else {
        Issue.record("expected the second command to apply")
        return
    }
    #expect(processor.apply(first, to: cart2) == .rejected(.staleRevision(current: 2), cart: cart2))
}

@Test func retryAfterJournalEvictionAppliesAgainWhenTheRevisionIsCurrent() throws {
    var processor = CartCommandProcessor(catalog: try makeCatalog(), journal: CartCommandJournal(maximumEntries: 1))
    let first = add(indomie, 1, at: 0)

    guard case let .applied(cart1, _) = processor.apply(first, to: try Cart()) else {
        Issue.record("expected the first command to apply")
        return
    }
    guard case let .applied(cart2, _) = processor.apply(add(aqua, 1, at: 1), to: cart1) else {
        Issue.record("expected the second command to apply")
        return
    }

    // Same id, refreshed revision: with the receipt evicted this is indistinguishable from a new command, so
    // it applies a second time. That is the boundary the journal's bound draws.
    let reused = CartCommand(id: first.id, expectedRevision: cart2.revision, kind: first.kind)
    guard case let .applied(cart3, receipt) = processor.apply(reused, to: cart2) else {
        Issue.record("expected the reused id to apply once the receipt was evicted")
        return
    }
    #expect(receipt.commandID == first.id)
    #expect(cart3.quantity(of: indomie) == 2)
    #expect(cart3.revision == 3)
}
