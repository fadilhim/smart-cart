//
//  PersistedCommandReceipt.swift
//  cart_device
//

import Foundation
import SwiftData
import SharedLogic

/// A `CartCommandReceipt` on disk, so a retried command is still recognised as a retry after a relaunch.
///
/// The receipt travels as JSON `Data` rather than as SwiftData properties: the domain stays free of
/// SwiftData and a receipt is only ever read back whole.
@Model
final class PersistedCommandReceipt {
    /// The command this receipt answers. Unique: one receipt per command id.
    @Attribute(.unique) var commandID: UUID
    /// The cart revision the command produced. Revisions increase by one per applied command, so this
    /// doubles as the apply order used to reload the journal oldest first.
    var appliedRevision: Int64
    /// `CartCommandReceipt` encoded with `JSONEncoder`.
    var payload: Data
    var recordedAt: Date

    init(receipt: CartCommandReceipt, recordedAt: Date = Date()) throws {
        self.commandID = receipt.commandID
        self.appliedRevision = Int64(clamping: receipt.appliedRevision)
        self.payload = try JSONEncoder().encode(receipt)
        self.recordedAt = recordedAt
    }
}
