//
//  RecommendationProvider.swift
//  cart_device
//

import Foundation
import SharedLogic

/// One product a strip may suggest. A value type so views never deal in the engine's tuples, and so a
/// suggestion always carries the name to show and the confidence it came with.
struct Recommendation: Identifiable, Equatable {
    /// The catalog product id the suggestion names, which is also its identity in a list.
    let productID: ProductID
    let displayName: String
    /// The engine's confidence, 0...1. Shown as a percentage and never used to change the cart.
    let confidence: Double

    var id: ProductID { productID }
}

/// Where a recommendation strip gets its suggestions. Implementations read the cart's lines and the catalog
/// and return products to show: they never write either.
protocol RecommendationProviding {
    /// Suggestions for the cart's current lines, in the order the provider wants them shown.
    func recommendations(for lines: [CartLine], catalog: Catalog) -> [Recommendation]
}

/// The app's only recommendation source, and it is demo output: it trains `AprioriEngine` on the hand-written
/// basket table below, then maps what the engine suggests onto catalog products.
///
/// Nothing here is a trained model, a personalisation service or a network call. The cart's lines are the only
/// input that comes from the app, so the strip moves with the cart, but the pairs it recommends come from
/// `sampleTransactions`, not from what anyone actually bought.
struct SampleRecommendationProvider: RecommendationProviding {
    /// DEMO DATA: one row per basket, as catalog barcodes. Hand-written for this demo and not measured from any
    /// real basket history, so the counts below are illustrative rather than observed. The rows use the seeded
    /// catalog's barcodes so a suggestion can be named: 99887 Tomato, 8997030380016 Apple, 8994887017676 OneMed
    /// Duckbill Mask, 9780141983769 Why We Sleep.
    ///
    /// `AprioriEngine` counts pairs across these rows, so editing them changes the output. Apple is the most
    /// common companion of Tomato, the mask trails both. The book appears once, below the engine's minimum
    /// support, so it is never suggested.
    static let sampleTransactions: [[String]] = [
        ["99887", "8997030380016"],
        ["99887", "8997030380016"],
        ["99887", "8997030380016"],
        ["99887", "8997030380016", "8994887017676"],
        ["99887", "8997030380016", "8994887017676"],
        ["99887", "8994887017676"],
        ["99887", "8994887017676"],
        ["8997030380016", "9780141983769"],
        ["99887", "8997030380016", "8994887017676"],
        ["99887", "8997030380016"],
    ]

    func recommendations(for lines: [CartLine], catalog: Catalog) -> [Recommendation] {
        guard !lines.isEmpty else { return [] }

        // The engine keys rules by the same string the cart uses for a product, so the cart's ids go straight in.
        let currentItems = lines.map(\.productID.rawValue)
        return Self.trainedEngine.getRecommendations(for: currentItems).compactMap { suggestion in
            // A suggested id the catalog does not hold is dropped rather than shown without a name.
            guard let product = catalog.product(for: ProductID(suggestion.item)) else { return nil }
            return Recommendation(
                productID: product.productID,
                displayName: product.displayName,
                confidence: suggestion.confidence
            )
        }
    }

    /// Trained once per process: the table never changes at runtime, and training reports itself on stdout.
    private static let trainedEngine: AprioriEngine = {
        let engine = AprioriEngine()
        engine.train(transactions: sampleTransactions)
        return engine
    }()
}
