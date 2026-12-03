import Foundation
import SwiftData

/// The persisted authority for a shopping session on the cart.
@Model
final class CartSession {
    @Attribute(.unique) var sessionID: UUID
    var revision: Int64
    var lifecycleState: String
    var counterpartPeerID: UUID?
    var createdAt: Date
    var updatedAt: Date

    init(sessionID: UUID = UUID(), now: Date = Date()) {
        self.sessionID = sessionID
        self.revision = 0
        self.lifecycleState = "active"
        self.counterpartPeerID = nil
        self.createdAt = now
        self.updatedAt = now
    }
}
