//
//  PersistedCartLine.swift
//  cart_device
//

import Foundation
import SwiftData

/// One line of the cart on disk. `SharedLogic.CartLine` stays the authority on what a line means; this
/// row is only its storage, written exclusively by `CartCommandService`.
///
/// `productID` is unique across the store, so only one session may hold cart lines at a time. Nothing rolls
/// a session over today; a rollover must clear these rows before a new session starts adding lines.
@Model
final class PersistedCartLine {
    /// The catalog product id, which is the barcode. One row per product, so a re-scan updates the line
    /// instead of adding a second one.
    @Attribute(.unique) var productID: String
    /// The cart session this line belongs to. Only the active session's lines are loaded.
    var sessionID: UUID
    var quantity: Int
    /// First-added order, ascending. A product keeps its position while it stays in the cart.
    var position: Int

    init(productID: String, sessionID: UUID, quantity: Int, position: Int) {
        self.productID = productID
        self.sessionID = sessionID
        self.quantity = quantity
        self.position = position
    }
}
