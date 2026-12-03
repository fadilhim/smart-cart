import Foundation

/// What a cart costs, and why. Pricing is a pure function of three values — a validated `Cart`, a `Catalog`
/// and a `PricingPolicy` — so the same three always produce the same totals and no view has to know which
/// product happens to be on promotion.
///
/// A promotion is data, not a branch: `PricingRule` names a product id, a quantity threshold and the shape
/// of the discount. Adding a new kind of promotion means adding one case to `PricingRule` and one arm to
/// `discount(for:line:subtotal:)`; nothing in the app targets learns about it.

// MARK: - Errors

/// Every way pricing can refuse to answer. Amounts are never guessed and never wrapped: a cart that cannot be
/// priced is reported, not approximated.
public enum PricingError: Error, Equatable, Sendable {
    /// A cart line names a product the catalog does not hold. There is no price to use, so pricing stops.
    case unknownProduct
    /// Money arithmetic would not fit in `Int`. Nothing wrapped.
    case arithmeticOverflow
    /// The policy breaks its own bounds: a percent outside 1...90, a threshold below 2, a fixed amount that is
    /// not positive, or two rules of the same kind on one product.
    case invalidPolicy
    /// A line's subtotal or discount is negative. Money is never negative in the domain, so no cart could have been
    /// priced into such a line.
    case negativeLineAmount
    /// A discount is larger than the amount it discounts, which would leave a negative total.
    case discountExceedsSubtotal
    /// A decoded `PricedLine` states a total that is not its `subtotal - discount`. The total is derived, so a
    /// stored line that disagrees with its own amounts fails to load instead of being shown.
    case lineTotalMismatch
}

// MARK: - Rules

/// One promotion, described by what it does to a line rather than by which product it belongs to.
///
/// Both cases fire on the line's own product only, and only once that line holds at least `minimumQuantity`
/// units; the threshold is inclusive. A product may carry one percent rule and one fixed rule at the same
/// time, and the shopper gets whichever is worth more.
///
/// Cases are the extension point for new promotions: add a case here, give it a `kind` and bounds in the
/// private helpers at the bottom of this file, and price it in `discount(for:line:subtotal:)`.
public enum PricingRule: Codable, Equatable, Sendable {
    /// Takes `percentOff` percent off the whole line.
    case buyQuantityPercentOff(productID: ProductID, minimumQuantity: Int, percentOff: Int)
    /// Takes `amountOff` off the whole line, never more than the line is worth.
    case buyQuantityFixedOff(productID: ProductID, minimumQuantity: Int, amountOff: Money)

    /// The product this rule belongs to, whichever case it is.
    public var productID: ProductID {
        switch self {
        case let .buyQuantityPercentOff(productID, _, _):
            return productID
        case let .buyQuantityFixedOff(productID, _, _):
            return productID
        }
    }

    /// How many units a line must hold before this rule applies, whichever case it is.
    public var minimumQuantity: Int {
        switch self {
        case let .buyQuantityPercentOff(_, minimumQuantity, _):
            return minimumQuantity
        case let .buyQuantityFixedOff(_, minimumQuantity, _):
            return minimumQuantity
        }
    }
}

/// The promotions in force, in the order the caller listed them. Rules are validated once on the way in, so
/// pricing never has to re-check them.
public struct PricingPolicy: Codable, Equatable, Sendable {
    public let rules: [PricingRule]

    /// Builds a policy, or throws `PricingError.invalidPolicy` when a rule is out of bounds or when two rules
    /// of the same kind target the same product. A second threshold for one product would make the shopper's
    /// discount depend on which rule was listed first, so it is refused instead of being resolved silently.
    public init(rules: [PricingRule]) throws {
        var targets: Set<RuleTarget> = []
        targets.reserveCapacity(rules.count)
        for rule in rules {
            guard rule.isWithinBounds else { throw PricingError.invalidPolicy }
            guard targets.insert(RuleTarget(productID: rule.productID, kind: rule.kind)).inserted else {
                throw PricingError.invalidPolicy
            }
        }
        self.rules = rules
    }

    /// A decoded policy is untrusted input, so decoding runs the same validation as the initializer.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(rules: container.decode([PricingRule].self, forKey: .rules))
    }
}

// MARK: - Priced cart

/// One cart line at its catalog price, with the discount that line earned.
public struct PricedLine: Codable, Equatable, Sendable {
    public let productID: ProductID
    public let quantity: Int
    public let unitPrice: Money
    /// `unitPrice × quantity`.
    public let subtotal: Money
    /// What the best matching rule took off this line, never more than `subtotal`.
    public let discount: Money
    /// `subtotal - discount`, derived rather than accepted, so a line cannot be built holding a total that disagrees
    /// with the two amounts it carries. The initializer is what makes that subtraction safe: `0 <= discount <=
    /// subtotal`, so the difference is a non-negative amount that cannot overflow.
    public var total: Money {
        Money(amount: subtotal.amount - discount.amount)
    }

    /// Validates the two amounts `total` is derived from, which is every way a line can be built or decoded.
    ///
    /// Throws `.negativeLineAmount` for a negative subtotal or discount and `.discountExceedsSubtotal` for a discount
    /// larger than its subtotal. Without this, a line holding subtotal `Int.min` would trap where it was read instead
    /// of being refused where it was made.
    public init(
        productID: ProductID,
        quantity: Int,
        unitPrice: Money,
        subtotal: Money,
        discount: Money
    ) throws {
        guard subtotal.amount >= 0, discount.amount >= 0 else { throw PricingError.negativeLineAmount }
        guard discount.amount <= subtotal.amount else { throw PricingError.discountExceedsSubtotal }
        self.productID = productID
        self.quantity = quantity
        self.unitPrice = unitPrice
        self.subtotal = subtotal
        self.discount = discount
    }

    private enum CodingKeys: String, CodingKey {
        case productID, quantity, unitPrice, subtotal, discount, total
    }

    /// The amounts are encoded as held, `total` included, so the wire carries the line the cart priced.
    ///
    /// A decoded line is checked against itself: the amounts are validated by the initializer, and a stated total that
    /// is not `subtotal - discount` fails to load rather than being displayed as it claims to be.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let subtotal = try container.decode(Money.self, forKey: .subtotal)
        let discount = try container.decode(Money.self, forKey: .discount)
        let statedTotal = try container.decode(Money.self, forKey: .total)
        try self.init(
            productID: try container.decode(ProductID.self, forKey: .productID),
            quantity: try container.decode(Int.self, forKey: .quantity),
            unitPrice: try container.decode(Money.self, forKey: .unitPrice),
            subtotal: subtotal,
            discount: discount
        )
        guard statedTotal.amount == subtotal.amount - discount.amount else {
            throw PricingError.lineTotalMismatch
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(productID, forKey: .productID)
        try container.encode(quantity, forKey: .quantity)
        try container.encode(unitPrice, forKey: .unitPrice)
        try container.encode(subtotal, forKey: .subtotal)
        try container.encode(discount, forKey: .discount)
        try container.encode(total, forKey: .total)
    }
}

/// What a cart costs: every line priced in cart order, plus the totals those lines reconcile to.
///
/// Two invariants hold by construction: `total == subtotal - discount`, and no component is negative. A line
/// is never discounted below zero, so a free line costs `Money.zero` rather than turning into a refund.
public struct CartPricing: Codable, Equatable, Sendable {
    public let lines: [PricedLine]
    public let subtotal: Money
    public let discount: Money
    public let total: Money

    /// Sums the lines rather than taking totals from the caller, so the invariants cannot be asserted by hand
    /// into disagreement. Throws `.arithmeticOverflow` when a sum does not fit in `Int`, and a line error
    /// (`.negativeLineAmount`, `.discountExceedsSubtotal`) when a line could not have been priced into.
    public init(lines: [PricedLine]) throws {
        var subtotal = Money.zero
        var discount = Money.zero
        for line in lines {
            guard
                line.subtotal.amount >= 0,
                line.discount.amount >= 0,
                line.discount.amount <= line.subtotal.amount
            else {
                throw PricingError.discountExceedsSubtotal
            }
            subtotal = try sum(subtotal, line.subtotal)
            discount = try sum(discount, line.discount)
        }
        guard discount.amount <= subtotal.amount else { throw PricingError.discountExceedsSubtotal }
        self.lines = lines
        self.subtotal = subtotal
        self.discount = discount
        self.total = Money(amount: subtotal.amount - discount.amount)
    }

    /// Totals are derived from the decoded lines, so a stored snapshot that claims totals it does not
    /// reconcile to fails to load instead of being trusted.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(lines: container.decode([PricedLine].self, forKey: .lines))
    }
}

// MARK: - Pricing

/// Prices `cart` under `policy`, reading every unit price from `catalog`.
///
/// Per line: `subtotal = unitPrice × quantity`, overflow-checked. Every rule for that line's product whose
/// threshold the line meets is evaluated and the largest discount wins; the losers are not recorded. A
/// percent discount is taken off the line subtotal with half-up rounding to the nearest rupiah; a fixed
/// discount is taken off whole and capped at the subtotal. Discounts are computed per line and then summed,
/// so the rounding order is defined by the cart's line order.
///
/// Throws `.unknownProduct` when a line has left the catalog, `.arithmeticOverflow` when any step does not fit in
/// `Int`, and a line error (`.negativeLineAmount`, `.discountExceedsSubtotal`) when a catalog price or a rule would
/// price a line into amounts no real line holds.
public func price(_ cart: Cart, catalog: Catalog, policy: PricingPolicy) throws -> CartPricing {
    var lines: [PricedLine] = []
    lines.reserveCapacity(cart.lines.count)

    for line in cart.lines {
        guard let product = catalog.product(for: line.productID) else {
            throw PricingError.unknownProduct
        }
        let subtotal = try checked { try product.unitPrice.multiplied(by: line.quantity) }
        let discount = try discount(for: line, subtotal: subtotal, policy: policy)
        lines.append(
            try PricedLine(
                productID: line.productID,
                quantity: line.quantity,
                unitPrice: product.unitPrice,
                subtotal: subtotal,
                discount: discount
            )
        )
    }

    return try CartPricing(lines: lines)
}

// MARK: - Promotion hints

/// A promotion the cart is one step away from: how many more units of one product earn a discount, and how much that
/// discount is worth. Advice for a screen, not a price: nothing here changes what the cart costs.
public struct PromoHint: Equatable, Sendable {
    public let productID: ProductID
    /// Units still needed to reach the rule's threshold. Always at least one.
    public let additionalUnitsRequired: Int
    /// The discount the line would earn at that quantity, in money rather than percent: what the shopper saves
    /// against the list price of those units.
    public let projectedDiscount: Money

    public init(productID: ProductID, additionalUnitsRequired: Int, projectedDiscount: Money) {
        self.productID = productID
        self.additionalUnitsRequired = additionalUnitsRequired
        self.projectedDiscount = projectedDiscount
    }
}

/// The promotions `cart` is one step short of, largest saving first.
///
/// A hint is only offered for a line that earns nothing today and holds fewer units than a rule for its product asks
/// for, and it is worth the discount the line would receive at that rule's threshold. The projection is priced by the
/// same rule evaluation a real line gets, so the best rule for the projected quantity is the one credited. A line
/// already earning a discount has nothing left to be told, and a hint worth nothing is not reported.
///
/// The order is total and independent of policy order or dictionary iteration: largest `projectedDiscount` first,
/// then `productID.rawValue` ascending.
///
/// Throws `.unknownProduct` when a line has left the catalog and `.arithmeticOverflow` when pricing the projected
/// quantity does not fit in `Int`, which are the failures `price` already reports.
public func promoHints(for cart: Cart, catalog: Catalog, policy: PricingPolicy) throws -> [PromoHint] {
    var hints: [PromoHint] = []
    hints.reserveCapacity(cart.lines.count)

    for line in cart.lines {
        guard let product = catalog.product(for: line.productID) else {
            throw PricingError.unknownProduct
        }
        let subtotal = try checked { try product.unitPrice.multiplied(by: line.quantity) }
        // A line that already earns something is not short of a promotion.
        guard try discount(for: line, subtotal: subtotal, policy: policy).amount == 0 else { continue }
        guard let hint = try bestHint(for: line, unitPrice: product.unitPrice, policy: policy) else { continue }
        hints.append(hint)
    }

    return hints.sorted {
        $0.projectedDiscount.amount != $1.projectedDiscount.amount
            ? $0.projectedDiscount.amount > $1.projectedDiscount.amount
            : $0.productID.rawValue < $1.productID.rawValue
    }
}

/// The one promotion a line is closest to, or nil when no rule for its product asks for more units than the line
/// holds.
///
/// Each such rule is projected on its own: the line priced as if it held that rule's threshold, then discounted the
/// way a real line at that quantity would be. The candidate worth the most wins, and of two worth the same the one
/// asking for fewer units does, so the answer never depends on which rule the policy listed first.
private func bestHint(for line: CartLine, unitPrice: Money, policy: PricingPolicy) throws -> PromoHint? {
    var best: PromoHint?
    for rule in policy.rules where rule.productID == line.productID {
        let minimumQuantity = rule.minimumQuantity
        guard minimumQuantity > line.quantity else { continue }
        let projectedSubtotal = try checked { try unitPrice.multiplied(by: minimumQuantity) }
        let projectedDiscount = try discount(
            for: CartLine(productID: line.productID, quantity: minimumQuantity),
            subtotal: projectedSubtotal,
            policy: policy
        )
        // Nothing saved is not worth telling the shopper about.
        guard projectedDiscount.amount > 0 else { continue }
        let candidate = PromoHint(
            productID: line.productID,
            additionalUnitsRequired: minimumQuantity - line.quantity,
            projectedDiscount: projectedDiscount
        )
        if isWorthMore(candidate, than: best) { best = candidate }
    }
    return best
}

/// Whether one hint is a better thing to show than another: more money first, then the shorter ask.
private func isWorthMore(_ candidate: PromoHint, than current: PromoHint?) -> Bool {
    guard let current else { return true }
    guard candidate.projectedDiscount.amount == current.projectedDiscount.amount else {
        return candidate.projectedDiscount.amount > current.projectedDiscount.amount
    }
    return candidate.additionalUnitsRequired < current.additionalUnitsRequired
}

// MARK: - Rule evaluation

/// The discount the shopper is best off with on this line, or zero when no rule applies.
private func discount(for line: CartLine, subtotal: Money, policy: PricingPolicy) throws -> Money {
    var best = Money.zero
    for rule in policy.rules {
        guard let candidate = try discount(for: rule, line: line, subtotal: subtotal) else { continue }
        // Strictly greater keeps the earlier rule on a tie, so the answer is defined by policy order rather
        // than by whichever rule happened to be evaluated last.
        if candidate.amount > best.amount {
            best = candidate
        }
    }
    return best
}

/// The discount one rule takes off a line, or `nil` when the line does not reach the rule's threshold or the
/// rule belongs to another product.
private func discount(for rule: PricingRule, line: CartLine, subtotal: Money) throws -> Money? {
    switch rule {
    case let .buyQuantityPercentOff(productID, minimumQuantity, percentOff):
        guard productID == line.productID, line.quantity >= minimumQuantity else { return nil }
        return try percentDiscount(percent: percentOff, of: subtotal)
    case let .buyQuantityFixedOff(productID, minimumQuantity, amountOff):
        guard productID == line.productID, line.quantity >= minimumQuantity else { return nil }
        // A fixed amount is a whole-line discount, so a large one stops at the line subtotal and the line
        // becomes free rather than negative.
        return amountOff.amount < subtotal.amount ? amountOff : subtotal
    }
}

// MARK: - Arithmetic

/// Percent of a whole-rupiah amount, rounded half-up to the nearest rupiah.
///
/// The rule as implemented is `floor((subtotal × percent + 50) / 100)` in integer arithmetic: an exact `.5`
/// rounds away from zero (`1_010 × 5% = 50.5` gives 51), where banker's rounding would give 50. The result is
/// capped at the subtotal, and both the multiply and the `+ 50` are overflow-checked.
private func percentDiscount(percent: Int, of subtotal: Money) throws -> Money {
    let (scaled, multiplyOverflowed) = subtotal.amount.multipliedReportingOverflow(by: percent)
    guard !multiplyOverflowed else { throw PricingError.arithmeticOverflow }
    let (nudged, addOverflowed) = scaled.addingReportingOverflow(50)
    guard !addOverflowed else { throw PricingError.arithmeticOverflow }
    let amount = nudged / 100
    return Money(amount: amount < subtotal.amount ? amount : subtotal.amount)
}

/// Reuses `Money`'s overflow-checked helpers and reports failure in pricing's own vocabulary.
private func checked(_ body: () throws -> Money) throws -> Money {
    do {
        return try body()
    } catch CartCommandRejection.arithmeticOverflow {
        throw PricingError.arithmeticOverflow
    }
}

private func sum(_ lhs: Money, _ rhs: Money) throws -> Money {
    try checked { try lhs.adding(rhs) }
}

// MARK: - Rule bounds

/// Identifies what a rule targets: one product, and which of the two discount shapes it uses.
private struct RuleTarget: Hashable {
    let productID: ProductID
    let kind: RuleKind
}

private enum RuleKind: Hashable {
    case percentOff
    case fixedOff
}

private extension PricingRule {
    var kind: RuleKind {
        switch self {
        case .buyQuantityPercentOff:
            return .percentOff
        case .buyQuantityFixedOff:
            return .fixedOff
        }
    }

    /// The bounds `PricingPolicy` enforces: a threshold worth calling a promotion, a percent that cannot be
    /// a giveaway or a surcharge, and a fixed amount that is actually a discount.
    var isWithinBounds: Bool {
        switch self {
        case let .buyQuantityPercentOff(_, minimumQuantity, percentOff):
            return minimumQuantity >= 2 && (1...90).contains(percentOff)
        case let .buyQuantityFixedOff(_, minimumQuantity, amountOff):
            return minimumQuantity >= 2 && amountOff.amount > 0
        }
    }
}
