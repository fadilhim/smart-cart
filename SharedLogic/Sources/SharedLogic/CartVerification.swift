import Foundation

/// Camera-assisted cart additions: a barcode scan opens an attempt for one product, camera detections gather
/// into it as observations, and the attempt resolves through exactly one documented path, because a detection
/// is an uncertain observation rather than a fact. Multi-object tracking is deliberately out of scope: the
/// supported workflow presents one item at a time, and tracking would not prove insertion, quantity or SKU
/// identity.

// MARK: - Observations

/// One camera sighting: a label, a score, the moment it was seen, and the model that saw it. A detection never
/// changes a cart on its own; it only contributes to the agreement rule that `VerificationSession` applies.
///
/// The name is `CartObservation` rather than `Observation` because a public type called `Observation` shadows
/// the Observation module for every file that imports this one, which breaks SwiftData and SwiftUI observation.
public struct CartObservation: Codable, Equatable, Sendable {
    public let label: String
    public let confidence: Double
    public let observedAt: Date
    public let modelVersion: String

    /// Throws `VerificationRejection.invalidConfidence` when `confidence` falls outside `0...1`, so a malformed
    /// score fails where it is created instead of quietly skewing agreement later.
    public init(label: String, confidence: Double, observedAt: Date, modelVersion: String) throws {
        guard (0...1).contains(confidence) else { throw VerificationRejection.invalidConfidence }
        self.label = label
        self.confidence = confidence
        self.observedAt = observedAt
        self.modelVersion = modelVersion
    }
}

// MARK: - Attempt

/// One product's observation window, opened by a barcode scan and closed by exactly one outcome.
///
/// `observations` is append-only and grows only through `VerificationSession.record`, which refuses an
/// observation that arrives after the deadline or after resolution and reports the refusal by throwing. The
/// struct itself is a plain record so it can be stored, sent or logged; the session is the only writer.
public struct VerificationAttempt: Codable, Equatable, Sendable {
    public let id: UUID
    public let productID: ProductID
    /// The label the catalog says this barcode should look like. Agreement means agreement with this string.
    public let expectedLabel: String
    public let openedAt: Date
    /// Fixed when the attempt opens; `retry` never moves it.
    public let deadline: Date
    public private(set) var observations: [CartObservation]

    public init(
        id: UUID = UUID(),
        productID: ProductID,
        expectedLabel: String,
        openedAt: Date,
        deadline: Date,
        observations: [CartObservation] = []
    ) {
        self.id = id
        self.productID = productID
        self.expectedLabel = expectedLabel
        self.openedAt = openedAt
        self.deadline = deadline
        self.observations = observations
    }

    /// The same attempt with one more observation. Only `VerificationSession` calls this, because that is where
    /// the append-only, deadline and resolution rules live.
    fileprivate func appending(_ observation: CartObservation) -> VerificationAttempt {
        var copy = self
        copy.observations.append(observation)
        return copy
    }

    /// The same attempt with its observations cleared, for a retry inside the original window.
    fileprivate func clearingObservations() -> VerificationAttempt {
        var copy = self
        copy.observations = []
        return copy
    }
}

// MARK: - Policy

/// The thresholds that decide when camera agreement may support a cart addition. Every field is injected so a
/// store, a device or a test can tighten or loosen the machine path without editing the resolution rule.
public struct VerificationPolicy: Sendable {
    /// Default 0.8: an observation below this score neither supports nor contradicts the expected label.
    public let minimumConfidence: Double
    /// Default 2: how many qualifying observations must agree before the machine path may resolve.
    public let minimumAgreementCount: Int
    /// Default 2 seconds: an observation older than this, measured at resolution, does not count.
    public let maximumObservationAge: TimeInterval
    /// Default 20 seconds: the observation window opened by a barcode scan.
    public let attemptTimeout: TimeInterval

    /// The documented defaults, already validated so callers can pass it without `try`.
    public static let standard = VerificationPolicy(
        uncheckedConfidence: 0.8,
        agreementCount: 2,
        observationAge: 2.0,
        timeout: 20.0
    )

    /// Throws `VerificationRejection.invalidPolicy` for an agreement count below one, a confidence outside
    /// `0...1`, or a negative age or timeout: each of those would make the resolution rule meaningless.
    public init(
        minimumConfidence: Double = 0.8,
        minimumAgreementCount: Int = 2,
        maximumObservationAge: TimeInterval = 2.0,
        attemptTimeout: TimeInterval = 20.0
    ) throws {
        guard (0...1).contains(minimumConfidence),
              minimumAgreementCount >= 1,
              maximumObservationAge >= 0,
              attemptTimeout >= 0
        else { throw VerificationRejection.invalidPolicy }
        self.init(
            uncheckedConfidence: minimumConfidence,
            agreementCount: minimumAgreementCount,
            observationAge: maximumObservationAge,
            timeout: attemptTimeout
        )
    }

    private init(uncheckedConfidence: Double, agreementCount: Int, observationAge: TimeInterval, timeout: TimeInterval) {
        minimumConfidence = uncheckedConfidence
        minimumAgreementCount = agreementCount
        maximumObservationAge = observationAge
        attemptTimeout = timeout
    }
}

// MARK: - Outcome

/// How an attempt ended, with the provenance a receipt or a screen needs: the machine supported the expected
/// label, the camera agreed on something else, nothing conclusive arrived, or a human decided.
public enum VerificationOutcome: Codable, Equatable, Sendable {
    /// `agreementCount` observations at or above `minimumConfidence` agreed on the attempt's expected label.
    case machineSupported(productID: ProductID, agreementCount: Int)
    /// The camera agreed on labels other than the expected one. A mismatch never adds to the cart.
    case flagMismatch(productID: ProductID, observedLabels: [String])
    case inconclusive(productID: ProductID, reason: InconclusiveReason)
    case manuallyConfirmed(productID: ProductID, reason: String)
    case cancelled(productID: ProductID, reason: String)

    /// Why an attempt ended without machine support. `timedOut` is the only reason the session produces on its
    /// own, at the deadline; the others let a caller name the conclusion it reached from the same observations.
    public enum InconclusiveReason: Codable, Equatable, Sendable {
        /// The deadline passed with no resolution.
        case timedOut
        /// Confident observations arrived but no label reached `minimumAgreementCount`.
        case insufficientAgreement
        /// The camera only ever reported the expected label below `minimumConfidence`.
        case lowConfidence
        /// The camera only ever reported labels the catalog cannot map to this product.
        case unsupportedLabel
    }
}

// MARK: - Rejection

/// Everything the verification core refuses, as one error type so callers can surface a reason instead of
/// dropping a detection or a correction silently.
public enum VerificationRejection: Error, Equatable, Sendable {
    /// The attempt already produced an outcome; a second resolution is refused.
    case attemptAlreadyResolved
    /// The attempt's deadline has passed, so its observation window is shut.
    case attemptExpired
    /// No attempt is pending for the product this attempt claims to be.
    case noPendingAttempt
    /// An observation arrived for an attempt that had already resolved.
    case observationAfterResolution
    /// A pending attempt already exists for this product; one at a time is the whole point.
    case duplicatePendingAttempt
    /// A confidence outside `0...1` came from the model or a caller.
    case invalidConfidence
    /// The attempt handed in carries a different expected label than the pending attempt it claims to be, so the
    /// observation cannot be attributed to it.
    case agreedLabelMismatch
    /// An injected policy would make the resolution rule meaningless.
    case invalidPolicy
    /// A manual confirmation arrived without a reason to record against it.
    case missingReason
}

// MARK: - Session

/// Owns the open attempts on this device: at most one pending attempt per product, each resolved at most once.
///
/// Usage: a barcode scan calls `openAttempt`, the camera feeds `record`, and the returned outcome decides what
/// the caller may do next. A `nil` outcome means the attempt is still gathering evidence. `expire` closes
/// attempts whose deadline passed, `cancel` abandons one, and `manualConfirm` is the human escape hatch for any
/// inconclusive or mismatched attempt. Nothing here mutates a cart.
///
/// ## Resolution rule
///
/// An attempt resolves `.machineSupported` only when at least `minimumAgreementCount` observations, each seen
/// within the last `maximumObservationAge` and each at or above `minimumConfidence`, agree on the attempt's
/// `expectedLabel`. If that many qualifying observations instead agree on a single different label, the attempt
/// resolves `.flagMismatch` and never `.machineSupported`. Anything else keeps the attempt pending until
/// `deadline`, where `expire` resolves it `.inconclusive(.timedOut)`; a human can override any of those outcomes
/// with `manualConfirm`.
public struct VerificationSession: Sendable {
    public let policy: VerificationPolicy

    /// The attempts still gathering evidence, keyed by the product they belong to.
    public private(set) var pending: [ProductID: VerificationAttempt]

    /// Attempt ids that already produced an outcome, so "at most once" survives the attempt leaving `pending`.
    private var resolvedAttemptIDs: Set<UUID>

    public init(policy: VerificationPolicy = .standard) {
        self.policy = policy
        pending = [:]
        resolvedAttemptIDs = []
    }

    /// Opens the observation window for one product, with its deadline `policy.attemptTimeout` after `now`.
    /// Throws `.duplicatePendingAttempt` while another attempt for the same product is pending.
    public mutating func openAttempt(
        productID: ProductID,
        expectedLabel: String,
        now: Date
    ) throws -> VerificationAttempt {
        guard pending[productID] == nil else { throw VerificationRejection.duplicatePendingAttempt }
        let attempt = VerificationAttempt(
            productID: productID,
            expectedLabel: expectedLabel,
            openedAt: now,
            deadline: now.addingTimeInterval(policy.attemptTimeout)
        )
        pending[productID] = attempt
        return attempt
    }

    /// Appends one observation to `attempt` and settles the attempt if the resolution rule is now met.
    ///
    /// Returns the outcome that closed the attempt, or `nil` while it stays pending. Throws
    /// `.observationAfterResolution` once the attempt resolved, `.attemptExpired` at or after its deadline, and
    /// `.noPendingAttempt` / `.agreedLabelMismatch` when `attempt` is not the pending one for its product.
    @discardableResult
    public mutating func record(
        observation: CartObservation,
        for attempt: VerificationAttempt,
        now: Date
    ) throws -> VerificationOutcome? {
        guard !resolvedAttemptIDs.contains(attempt.id) else { throw VerificationRejection.observationAfterResolution }
        guard let current = pending[attempt.productID], current.id == attempt.id else {
            throw VerificationRejection.noPendingAttempt
        }
        guard current.expectedLabel == attempt.expectedLabel else { throw VerificationRejection.agreedLabelMismatch }
        guard now < current.deadline else { throw VerificationRejection.attemptExpired }

        let updated = current.appending(observation)
        if let outcome = settledOutcome(for: updated, now: now) {
            close(updated)
            return outcome
        }
        pending[updated.productID] = updated
        return nil
    }

    /// Clears the observations gathered so far and reopens the observation window, returning the restarted
    /// attempt. The deadline is the original one, so a retried attempt still times out when the scan's window
    /// runs out. Throws `.attemptAlreadyResolved`, `.noPendingAttempt` or `.attemptExpired`.
    public mutating func retry(attempt: VerificationAttempt, now: Date) throws -> VerificationAttempt {
        let current = try pendingAttempt(matching: attempt)
        guard now < current.deadline else { throw VerificationRejection.attemptExpired }
        let restarted = current.clearingObservations()
        pending[restarted.productID] = restarted
        return restarted
    }

    /// Abandons an attempt, recording why. Cancelling is valid at any point before resolution, including after
    /// the deadline, because stopping a wrong scan should never be blocked.
    @discardableResult
    public mutating func cancel(attempt: VerificationAttempt, reason: String) throws -> VerificationOutcome {
        let current = try pendingAttempt(matching: attempt)
        let outcome = VerificationOutcome.cancelled(productID: current.productID, reason: reason)
        close(current)
        return outcome
    }

    /// Resolves a human override, which is the documented escape hatch for every inconclusive or mismatched
    /// attempt. The reason is required and is carried into the outcome; a blank reason throws `.missingReason`.
    /// A confirmation is accepted after the deadline, because the operator can still see the item in the cart,
    /// so `now` is there to read the operator's clock rather than to gate the confirmation.
    @discardableResult
    public mutating func manualConfirm(
        attempt: VerificationAttempt,
        reason: String,
        now: Date
    ) throws -> VerificationOutcome {
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw VerificationRejection.missingReason }
        let current = try pendingAttempt(matching: attempt)
        let outcome = VerificationOutcome.manuallyConfirmed(productID: current.productID, reason: trimmed)
        close(current)
        return outcome
    }

    /// Resolves every pending attempt whose deadline has passed with `.inconclusive(.timedOut)`, oldest deadline
    /// first, and returns those outcomes. Call it from a timer; recording already refuses expired observations,
    /// so an unswept attempt cannot grow after its deadline.
    public mutating func expire(now: Date) -> [VerificationOutcome] {
        let due = pending.values
            .filter { now >= $0.deadline }
            .sorted { lhs, rhs in
                lhs.deadline == rhs.deadline ? lhs.productID.rawValue < rhs.productID.rawValue : lhs.deadline < rhs.deadline
            }
        return due.map { attempt in
            close(attempt)
            return VerificationOutcome.inconclusive(productID: attempt.productID, reason: .timedOut)
        }
    }

    // MARK: Resolution

    /// The outcome the attempt has earned from the observations it holds, or `nil` while it is still pending.
    private func settledOutcome(for attempt: VerificationAttempt, now: Date) -> VerificationOutcome? {
        let recent = attempt.observations.filter { now.timeIntervalSince($0.observedAt) <= policy.maximumObservationAge }
        let confident = recent.filter { $0.confidence >= policy.minimumConfidence }

        let supporting = confident.filter { $0.label == attempt.expectedLabel }
        if supporting.count >= policy.minimumAgreementCount {
            return .machineSupported(productID: attempt.productID, agreementCount: supporting.count)
        }

        let dissenting = confident.filter { $0.label != attempt.expectedLabel }
        let agreedElsewhere = Dictionary(grouping: dissenting, by: \.label).values.contains {
            $0.count >= policy.minimumAgreementCount
        }
        guard agreedElsewhere else { return nil }
        return .flagMismatch(productID: attempt.productID, observedLabels: Set(dissenting.map(\.label)).sorted())
    }

    /// The pending attempt `attempt` refers to, rejecting anything already resolved or no longer open.
    private func pendingAttempt(matching attempt: VerificationAttempt) throws -> VerificationAttempt {
        guard !resolvedAttemptIDs.contains(attempt.id) else { throw VerificationRejection.attemptAlreadyResolved }
        guard let current = pending[attempt.productID], current.id == attempt.id else {
            throw VerificationRejection.noPendingAttempt
        }
        guard current.expectedLabel == attempt.expectedLabel else { throw VerificationRejection.agreedLabelMismatch }
        return current
    }

    /// Takes the attempt out of `pending` and remembers that it can never resolve again.
    private mutating func close(_ attempt: VerificationAttempt) {
        pending.removeValue(forKey: attempt.productID)
        resolvedAttemptIDs.insert(attempt.id)
    }
}
