import Foundation
import Testing
@testable import SharedLogic

private let apple = ProductID("8997030380016")
private let tomato = ProductID("99887")
private let mask = ProductID("8994887017676")
private let bulky = ProductID("bulky-item")
private let pin = ProductID("55555")
private let missing = ProductID("0000000000000")

private func makeCatalog() throws -> Catalog {
    try Catalog(products: [
        CatalogProduct(productID: apple, displayName: "Apple", unitPrice: Money(amount: 8_000)),
        CatalogProduct(productID: tomato, displayName: "Tomato", unitPrice: Money(amount: 12_000)),
        CatalogProduct(productID: mask, displayName: "Duckbill Mask", unitPrice: Money(amount: 505)),
    ])
}

private func makeCart(_ lines: [(productID: ProductID, quantity: Int)]) throws -> Cart {
    try Cart(lines: lines.map { CartLine(productID: $0.productID, quantity: $0.quantity) })
}

private func makePolicy(_ rules: [PricingRule]) throws -> PricingPolicy {
    try PricingPolicy(rules: rules)
}

@Test func lineBelowItsThresholdIsToldHowManyMoreUnitsSaveWhat() throws {
    // Two more apples cost 24_000 and the rule takes 10% off that.
    let policy = try makePolicy([.buyQuantityPercentOff(productID: apple, minimumQuantity: 3, percentOff: 10)])
    let hints = try promoHints(for: try makeCart([(apple, 1)]), catalog: try makeCatalog(), policy: policy)

    #expect(hints == [
        PromoHint(productID: apple, additionalUnitsRequired: 2, projectedDiscount: Money(amount: 2_400)),
    ])
}

@Test func lineAtItsThresholdIsNotToldToBuyMore() throws {
    let policy = try makePolicy([.buyQuantityPercentOff(productID: apple, minimumQuantity: 3, percentOff: 10)])
    let hints = try promoHints(for: try makeCart([(apple, 3)]), catalog: try makeCatalog(), policy: policy)

    #expect(hints.isEmpty)
}

@Test func lineAboveItsThresholdIsNotToldToBuyMore() throws {
    let policy = try makePolicy([.buyQuantityPercentOff(productID: apple, minimumQuantity: 3, percentOff: 10)])
    let hints = try promoHints(for: try makeCart([(apple, 5)]), catalog: try makeCatalog(), policy: policy)

    #expect(hints.isEmpty)
}

@Test func lineAlreadyEarningADiscountIsNotToldToBuyMore() throws {
    let policy = try makePolicy([.buyQuantityPercentOff(productID: apple, minimumQuantity: 2, percentOff: 10)])
    let cart = try makeCart([(apple, 2)])
    // The line is discounted, so there is no promotion to point it at.
    #expect(try price(cart, catalog: try makeCatalog(), policy: policy).discount == Money(amount: 1_600))
    #expect(try promoHints(for: cart, catalog: try makeCatalog(), policy: policy).isEmpty)
}

@Test func fixedAmountRuleHintCarriesTheWholeAmountOff() throws {
    // One more tomato reaches the threshold; the saving is the fixed 5_000, not a percentage of anything.
    let policy = try makePolicy([
        .buyQuantityFixedOff(productID: tomato, minimumQuantity: 2, amountOff: Money(amount: 5_000)),
    ])
    let hints = try promoHints(for: try makeCart([(tomato, 1)]), catalog: try makeCatalog(), policy: policy)

    #expect(hints == [
        PromoHint(productID: tomato, additionalUnitsRequired: 1, projectedDiscount: Money(amount: 5_000)),
    ])
}

@Test func hintCreditsTheBestRuleAtTheProjectedQuantity() throws {
    // 3 apples earn 2_400 from the percent rule; 4 earn 5_000 from the fixed one, so the better advice is the
    // fixed rule's threshold even though the percent rule asks for fewer units.
    let policy = try makePolicy([
        .buyQuantityPercentOff(productID: apple, minimumQuantity: 3, percentOff: 10),
        .buyQuantityFixedOff(productID: apple, minimumQuantity: 4, amountOff: Money(amount: 5_000)),
    ])
    let hints = try promoHints(for: try makeCart([(apple, 2)]), catalog: try makeCatalog(), policy: policy)

    #expect(hints == [
        PromoHint(productID: apple, additionalUnitsRequired: 2, projectedDiscount: Money(amount: 5_000)),
    ])
}

@Test func projectedQuantityCreditsTheWholePolicyNotJustItsOwnRule() throws {
    // At 4 apples 25% of 32_000 (8_000) beats the fixed 5_000 that got the line there. A projection that only priced
    // the rule whose threshold it was projecting would report 5_000 and understate the saving.
    let percent = PricingRule.buyQuantityPercentOff(productID: apple, minimumQuantity: 3, percentOff: 25)
    let fixed = PricingRule.buyQuantityFixedOff(productID: apple, minimumQuantity: 4, amountOff: Money(amount: 5_000))
    let cart = try makeCart([(apple, 2)])

    // The same answer whichever order the policy lists the two rules in.
    for rules in [[percent, fixed], [fixed, percent]] {
        let hints = try promoHints(for: cart, catalog: try makeCatalog(), policy: try makePolicy(rules))
        #expect(hints == [
            PromoHint(productID: apple, additionalUnitsRequired: 2, projectedDiscount: Money(amount: 8_000)),
        ])
    }
}

@Test func tieForTheSameSavingAsksForFewerUnits() throws {
    // Both thresholds are worth 2_000 to this line: 2 units of the fixed rule's threshold, and 4 units where the
    // fixed 2_000 beats 5% of 32_000. Equal money means the shorter ask wins, in either policy order.
    let fixed = PricingRule.buyQuantityFixedOff(productID: apple, minimumQuantity: 2, amountOff: Money(amount: 2_000))
    let percent = PricingRule.buyQuantityPercentOff(productID: apple, minimumQuantity: 4, percentOff: 5)
    let cart = try makeCart([(apple, 1)])

    for rules in [[fixed, percent], [percent, fixed]] {
        let hints = try promoHints(for: cart, catalog: try makeCatalog(), policy: try makePolicy(rules))
        #expect(hints == [
            PromoHint(productID: apple, additionalUnitsRequired: 1, projectedDiscount: Money(amount: 2_000)),
        ])
    }
}

@Test func hintWorthNothingIsNotReported() throws {
    // 2 pins cost 10, and 1% of that rounds down to no rupiah: there is no saving to promise.
    let catalog = try Catalog(products: [
        CatalogProduct(productID: pin, displayName: "Pin", unitPrice: Money(amount: 5)),
    ])
    let policy = try makePolicy([.buyQuantityPercentOff(productID: pin, minimumQuantity: 2, percentOff: 1)])

    #expect(try promoHints(for: try makeCart([(pin, 1)]), catalog: catalog, policy: policy).isEmpty)
}

@Test func fixedHintIsCappedAtTheProjectedSubtotal() throws {
    // The mask's fixed 5_000 is worth more than 2 units cost (1_010), so the saving is what the line would actually
    // come off by, exactly as `price` caps a real line.
    let policy = try makePolicy([
        .buyQuantityFixedOff(productID: mask, minimumQuantity: 2, amountOff: Money(amount: 5_000)),
    ])
    let hints = try promoHints(for: try makeCart([(mask, 1)]), catalog: try makeCatalog(), policy: policy)

    #expect(hints == [
        PromoHint(productID: mask, additionalUnitsRequired: 1, projectedDiscount: Money(amount: 1_010)),
    ])
}

@Test func hintsAreOrderedBySavingThenByProductID() throws {
    let policy = try makePolicy([
        .buyQuantityFixedOff(productID: apple, minimumQuantity: 2, amountOff: Money(amount: 1_000)),
        .buyQuantityFixedOff(productID: tomato, minimumQuantity: 2, amountOff: Money(amount: 5_000)),
        .buyQuantityFixedOff(productID: mask, minimumQuantity: 2, amountOff: Money(amount: 1_000)),
    ])
    // The biggest saving comes first; the two equal savers then follow in raw value order, which reads mask
    // ("8994…") before apple ("8997…") regardless of the order they sit in the cart.
    let hints = try promoHints(
        for: try makeCart([(apple, 1), (tomato, 1), (mask, 1)]),
        catalog: try makeCatalog(),
        policy: policy
    )

    #expect(hints.map(\.productID) == [tomato, mask, apple])
    #expect(hints.map(\.projectedDiscount) == [
        Money(amount: 5_000), Money(amount: 1_000), Money(amount: 1_000),
    ])
}

@Test func emptyCartHasNoHints() throws {
    #expect(try promoHints(for: try makeCart([]), catalog: try makeCatalog(), policy: makePolicy([])).isEmpty)
}

@Test func promoHintForAProductMissingFromTheCatalogIsRejected() throws {
    let policy = try makePolicy([.buyQuantityFixedOff(productID: missing, minimumQuantity: 2, amountOff: Money(amount: 1_000))])
    #expect(throws: PricingError.unknownProduct) {
        try promoHints(for: try makeCart([(missing, 1)]), catalog: try makeCatalog(), policy: policy)
    }
}

@Test func projectingTheThresholdRejectsOverflowInsteadOfWrapping() throws {
    let catalog = try Catalog(products: [
        CatalogProduct(productID: bulky, displayName: "Bulky", unitPrice: Money(amount: .max)),
    ])
    let policy = try makePolicy([
        .buyQuantityPercentOff(productID: bulky, minimumQuantity: 2, percentOff: 10),
    ])

    // One unit fits; the two units the rule asks for do not.
    #expect(throws: PricingError.arithmeticOverflow) {
        try promoHints(for: try makeCart([(bulky, 1)]), catalog: catalog, policy: policy)
    }
}
