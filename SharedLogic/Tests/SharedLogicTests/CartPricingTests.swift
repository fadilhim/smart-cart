import Foundation
import Testing
@testable import SharedLogic

private let apple = ProductID("8997030380016")
private let tomato = ProductID("99887")
private let mask = ProductID("8994887017676")
private let bulky = ProductID("bulky-item")
private let huge = ProductID("huge-item")
private let missing = ProductID("0000000000000")

private func makeCatalog() throws -> Catalog {
    try Catalog(products: [
        CatalogProduct(productID: apple, displayName: "Apple", unitPrice: Money(amount: 8_000)),
        CatalogProduct(productID: tomato, displayName: "Tomato", unitPrice: Money(amount: 12_000)),
        // An odd unit price so a percent discount lands on a .5 boundary (505 × 2 = 1_010, 5% = 50.5).
        CatalogProduct(productID: mask, displayName: "Duckbill Mask", unitPrice: Money(amount: 505)),
    ])
}

private func makeCart(_ lines: [(productID: ProductID, quantity: Int)]) throws -> Cart {
    try Cart(lines: lines.map { CartLine(productID: $0.productID, quantity: $0.quantity) })
}

private func makePolicy(_ rules: [PricingRule]) throws -> PricingPolicy {
    try PricingPolicy(rules: rules)
}

@Test func cartWithoutDiscountRulesPricesAtCatalogPrices() throws {
    let pricing = try price(
        makeCart([(productID: tomato, quantity: 2)]),
        catalog: makeCatalog(),
        policy: makePolicy([])
    )

    let line = try #require(pricing.lines.first)
    #expect(line.unitPrice == Money(amount: 12_000))
    #expect(line.subtotal == Money(amount: 24_000))
    #expect(line.discount == .zero)
    #expect(line.total == Money(amount: 24_000))
    #expect(pricing.discount == .zero)
    #expect(pricing.total == Money(amount: 24_000))
}

@Test func ruleBelowItsQuantityThresholdLeavesTheLineAtFullPrice() throws {
    let policy = try makePolicy([.buyQuantityPercentOff(productID: apple, minimumQuantity: 3, percentOff: 10)])
    let pricing = try price(makeCart([(productID: apple, quantity: 2)]), catalog: makeCatalog(), policy: policy)

    #expect(pricing.discount == .zero)
    #expect(pricing.lines.map(\.total) == [Money(amount: 16_000)])
}

@Test func ruleAtItsQuantityThresholdDiscountsTheLine() throws {
    let policy = try makePolicy([.buyQuantityPercentOff(productID: apple, minimumQuantity: 3, percentOff: 10)])
    let pricing = try price(makeCart([(productID: apple, quantity: 3)]), catalog: makeCatalog(), policy: policy)

    #expect(pricing.subtotal == Money(amount: 24_000))
    #expect(pricing.discount == Money(amount: 2_400))
    #expect(pricing.total == Money(amount: 21_600))
}

/// 1_010 × 5% is 50.5 rupiah: half-up rounds to 51, where banker's rounding would give 50.
@Test func percentDiscountRoundsHalfUpToTheNearestRupiah() throws {
    let policy = try makePolicy([.buyQuantityPercentOff(productID: mask, minimumQuantity: 2, percentOff: 5)])
    let pricing = try price(makeCart([(productID: mask, quantity: 2)]), catalog: makeCatalog(), policy: policy)

    #expect(pricing.subtotal == Money(amount: 1_010))
    #expect(pricing.discount == Money(amount: 51))
    #expect(pricing.total == Money(amount: 959))
}

@Test func fixedDiscountIsCappedAtTheLineSubtotal() throws {
    let policy = try makePolicy([.buyQuantityFixedOff(productID: mask, minimumQuantity: 2, amountOff: Money(amount: 5_000))])
    let pricing = try price(makeCart([(productID: mask, quantity: 2)]), catalog: makeCatalog(), policy: policy)

    #expect(pricing.subtotal == Money(amount: 1_010))
    #expect(pricing.discount == Money(amount: 1_010))
    #expect(pricing.total == .zero)
}

@Test func theLargerOfTwoRulesOnOneProductApplies() throws {
    // 3 apples cost 24_000: 10% is 2_400, the fixed 5_000 is worth more.
    let percent = PricingRule.buyQuantityPercentOff(productID: apple, minimumQuantity: 3, percentOff: 10)
    let fixed = PricingRule.buyQuantityFixedOff(productID: apple, minimumQuantity: 3, amountOff: Money(amount: 5_000))
    let cart = try makeCart([(productID: apple, quantity: 3)])

    for rules in [[percent, fixed], [fixed, percent]] {
        let pricing = try price(cart, catalog: makeCatalog(), policy: makePolicy(rules))
        #expect(pricing.discount == Money(amount: 5_000))
        #expect(pricing.total == Money(amount: 19_000))
    }
}

@Test func rulesOnSeparateProductsApplyToTheirOwnLines() throws {
    let policy = try makePolicy([
        .buyQuantityPercentOff(productID: apple, minimumQuantity: 3, percentOff: 10),
        .buyQuantityFixedOff(productID: tomato, minimumQuantity: 2, amountOff: Money(amount: 1_000)),
    ])
    let pricing = try price(
        makeCart([(productID: apple, quantity: 3), (productID: tomato, quantity: 2)]),
        catalog: makeCatalog(),
        policy: policy
    )

    #expect(pricing.lines.map(\.discount) == [Money(amount: 2_400), Money(amount: 1_000)])
    #expect(pricing.subtotal == Money(amount: 48_000))
    #expect(pricing.discount == Money(amount: 3_400))
    #expect(pricing.total == Money(amount: 44_600))
}

@Test func subtotalDiscountAndTotalReconcile() throws {
    let policy = try makePolicy([.buyQuantityPercentOff(productID: tomato, minimumQuantity: 2, percentOff: 15)])
    let pricing = try price(
        makeCart([(productID: tomato, quantity: 4), (productID: apple, quantity: 1)]),
        catalog: makeCatalog(),
        policy: policy
    )

    for line in pricing.lines {
        #expect(line.subtotal == (try line.unitPrice.multiplied(by: line.quantity)))
        #expect(line.total == Money(amount: line.subtotal.amount - line.discount.amount))
    }
    #expect(pricing.subtotal == Money(amount: 56_000))
    #expect(pricing.discount == Money(amount: 7_200))
    #expect(pricing.total == Money(amount: 48_800))
    #expect(pricing.total == Money(amount: pricing.subtotal.amount - pricing.discount.amount))
}

@Test func lineTotalIsDerivedAndAStatedOneThatDisagreesIsRefused() throws {
    // A line reports its own total as `subtotal - discount`, so a row and the summary cannot disagree about what it
    // costs. A stored line that states a different total is refused rather than trusted.
    let line = try PricedLine(
        productID: apple,
        quantity: 1,
        unitPrice: Money(amount: 100),
        subtotal: Money(amount: 100),
        discount: Money(amount: 10)
    )
    #expect(line.total == Money(amount: 90))

    let inconsistent = Data("""
    {"productID":"8997030380016","quantity":1,"unitPrice":100,"subtotal":100,"discount":10,"total":1}
    """.utf8)
    #expect(throws: PricingError.lineTotalMismatch) {
        _ = try JSONDecoder().decode(PricedLine.self, from: inconsistent)
    }
}

@Test func lineWithANegativeAmountIsRefusedRatherThanTrapping() throws {
    // The total is `subtotal - discount` and is read on every screen, so the amounts are validated where the line is
    // made. Without that, a line holding subtotal `Int.min` would trap on the subtraction instead of being refused.
    #expect(throws: PricingError.negativeLineAmount) {
        _ = try PricedLine(
            productID: apple,
            quantity: 1,
            unitPrice: Money(amount: 1),
            subtotal: Money(amount: .min),
            discount: Money(amount: 1)
        )
    }
    #expect(throws: PricingError.negativeLineAmount) {
        _ = try PricedLine(
            productID: apple,
            quantity: 1,
            unitPrice: Money(amount: 1),
            subtotal: Money(amount: 100),
            discount: Money(amount: -1)
        )
    }
    // Decoding runs the same validation, so a stored line cannot carry an amount no cart could have been priced into.
    let outlying = Data("""
    {"productID":"8997030380016","quantity":1,"unitPrice":1,"subtotal":-9223372036854775808,"discount":1,"total":0}
    """.utf8)
    #expect(throws: PricingError.negativeLineAmount) {
        _ = try JSONDecoder().decode(PricedLine.self, from: outlying)
    }
}

@Test func productMissingFromTheCatalogIsRejected() throws {
    let cart = try makeCart([(productID: missing, quantity: 1)])
    #expect(throws: PricingError.unknownProduct) {
        try price(cart, catalog: makeCatalog(), policy: makePolicy([]))
    }
}

@Test func pricingRejectsOverflowInsteadOfWrapping() throws {
    let catalog = try Catalog(products: [
        CatalogProduct(productID: bulky, displayName: "Bulky", unitPrice: Money(amount: .max)),
        CatalogProduct(productID: huge, displayName: "Huge", unitPrice: Money(amount: .max / 4)),
    ])
    let percentage = try makePolicy([.buyQuantityPercentOff(productID: huge, minimumQuantity: 2, percentOff: 90)])

    // Subtotalling two units of the most expensive product overflows.
    #expect(throws: PricingError.arithmeticOverflow) {
        try price(makeCart([(productID: bulky, quantity: 2)]), catalog: catalog, policy: makePolicy([]))
    }
    // The subtotal fits, but multiplying it by the percent does not.
    #expect(throws: PricingError.arithmeticOverflow) {
        try price(makeCart([(productID: huge, quantity: 2)]), catalog: catalog, policy: percentage)
    }
}

@Test func policyRejectsPercentOutsideOneToNinety() throws {
    for percentOff in [0, 91, -5] {
        #expect(throws: PricingError.invalidPolicy) {
            try PricingPolicy(rules: [
                .buyQuantityPercentOff(productID: apple, minimumQuantity: 2, percentOff: percentOff),
            ])
        }
    }
}

@Test func policyRejectsMinimumQuantityBelowTwo() throws {
    #expect(throws: PricingError.invalidPolicy) {
        try PricingPolicy(rules: [
            .buyQuantityPercentOff(productID: apple, minimumQuantity: 1, percentOff: 10),
        ])
    }
    #expect(throws: PricingError.invalidPolicy) {
        try PricingPolicy(rules: [
            .buyQuantityFixedOff(productID: apple, minimumQuantity: 1, amountOff: Money(amount: 1_000)),
        ])
    }
}

@Test func policyRejectsFixedAmountThatIsNotPositive() throws {
    for amount in [0, -1_000] {
        #expect(throws: PricingError.invalidPolicy) {
            try PricingPolicy(rules: [
                .buyQuantityFixedOff(productID: apple, minimumQuantity: 2, amountOff: Money(amount: amount)),
            ])
        }
    }
}

@Test func policyRejectsTwoRulesOfTheSameKindOnOneProduct() throws {
    let percent = PricingRule.buyQuantityPercentOff(productID: apple, minimumQuantity: 2, percentOff: 10)
    let secondPercent = PricingRule.buyQuantityPercentOff(productID: apple, minimumQuantity: 3, percentOff: 20)
    let fixed = PricingRule.buyQuantityFixedOff(productID: apple, minimumQuantity: 2, amountOff: Money(amount: 1_000))

    #expect(throws: PricingError.invalidPolicy) { try PricingPolicy(rules: [percent, secondPercent]) }
    #expect(throws: PricingError.invalidPolicy) { try PricingPolicy(rules: [percent, percent]) }
    // One rule of each kind on the same product is allowed: the shopper gets whichever is worth more.
    #expect(try PricingPolicy(rules: [percent, fixed]).rules.count == 2)
}
