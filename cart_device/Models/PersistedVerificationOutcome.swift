//
//  PersistedVerificationOutcome.swift
//  cart_device
//

import Foundation
import SwiftData
import SharedLogic

/// One settled verification attempt, kept as the provenance of a cart change or of a refusal.
///
/// A final resolution leaves `VerificationSession`: the session keeps only the attempts that still owe a
/// decision, and a settled attempt is dropped (`machineSupported`, `manuallyConfirmed`, `cancelled`) or held for a
/// human (`flagMismatch`, `inconclusive`, until they decide). So for a final outcome this row is the only record
/// that the attempt happened.
///
/// The row is attempted before the cart acts on the outcome, but it is never a precondition: if the store refuses
/// the write, `VerificationCoordinator` keeps the outcome in memory and retries it rather than blocking the cart,
/// and no screen claims the record exists until it does.
///
/// The outcome travels as JSON `Data` rather than as SwiftData properties, so the domain stays free of SwiftData
/// and the whole decision (product, agreement count, observed labels, the machine read a human overrode, the
/// reason they gave) is read back as one value.
@Model
final class PersistedVerificationOutcome {
    /// The row's stable identity. `VerificationCoordinator` creates it once per outcome and reuses it on every
    /// retry, so a write that is attempted twice updates one row instead of leaving two.
    @Attribute(.unique) var id: UUID
    /// The product the attempt was for, as `ProductID.rawValue`.
    var productID: String
    /// The outcome's case name: `machineSupported`, `flagMismatch`, `inconclusive`, `manuallyConfirmed` or
    /// `cancelled`. Denormalised so rows can be filtered without decoding every payload.
    var kind: String
    var recordedAt: Date
    /// `VerificationOutcome` encoded with `JSONEncoder`.
    var payload: Data

    init(id: UUID = UUID(), outcome: VerificationOutcome, recordedAt: Date = Date()) throws {
        self.id = id
        self.productID = outcome.productID.rawValue
        self.kind = outcome.caseName
        self.recordedAt = recordedAt
        self.payload = try JSONEncoder().encode(outcome)
    }
}

extension VerificationOutcome {
    /// The product this outcome settled.
    var productID: ProductID {
        switch self {
        case let .machineSupported(productID, _): productID
        case let .flagMismatch(productID, _): productID
        case let .inconclusive(productID, _): productID
        case let .manuallyConfirmed(productID, _, _, _): productID
        case let .cancelled(productID, _): productID
        }
    }

    /// The outcome's case name, for a human reading stored rows and for filtering them.
    var caseName: String {
        switch self {
        case .machineSupported: "machineSupported"
        case .flagMismatch: "flagMismatch"
        case .inconclusive: "inconclusive"
        case .manuallyConfirmed: "manuallyConfirmed"
        case .cancelled: "cancelled"
        }
    }
}
