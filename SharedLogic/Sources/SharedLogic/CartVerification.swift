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

    private enum CodingKeys: String, CodingKey {
        case label, confidence, observedAt, modelVersion
    }

    /// Throws `VerificationRejection.invalidConfidence` when `confidence` falls outside `0...1`, so a malformed
    /// score fails where it is created instead of quietly skewing agreement later.
    public init(label: String, confidence: Double, observedAt: Date, modelVersion: String) throws {
        guard (0...1).contains(confidence) else { throw VerificationRejection.invalidConfidence }
        self.label = label
        self.confidence = confidence
        self.observedAt = observedAt
        self.modelVersion = modelVersion
    }

    /// Decodes through the validating initializer, so a stored or received observation cannot smuggle a
    /// confidence of 100 past the check the initializer performs.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            label: container.decode(String.self, forKey: .label),
            confidence: container.decode(Double.self, forKey: .confidence),
            observedAt: container.decode(Date.self, forKey: .observedAt),
            modelVersion: container.decode(String.self, forKey: .modelVersion)
        )
    }
}

// MARK: - Attempt

/// One product's observation window, opened by a barcode scan and decided exactly once.
///
/// `observations` is append-only and grows only through `VerificationSession.record`, which refuses an
/// observation that arrives after the deadline or after any resolution and reports the refusal by throwing. The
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
    /// The decision this attempt reached, or `nil` while it is still gathering evidence. A mismatch or an
    /// inconclusive read is a decision too: it settles that the machine will not vouch for the item, and leaves
    /// the attempt waiting for a human.
    public private(set) var resolution: Resolution?
    /// True once the session has seen a call for this attempt past `deadline`. Evidence is refused from then on,
    /// whatever clock a later call supplies, because a shut window must not reopen. The flag lives on the attempt,
    /// so it is collected with the attempt instead of accumulating in the session.
    public private(set) var isWindowClosed: Bool

    /// What settled an attempt, mirroring `VerificationOutcome` without repeating the product it belongs to.
    public enum Resolution: Codable, Equatable, Sendable {
        /// Enough qualifying observations agreed on the expected label.
        case machineSupported(agreementCount: Int)
        /// The camera agreed on labels other than the expected label. Never supports an addition.
        case flagMismatch(observedLabels: [String])
        /// No machine support, for the stated reason.
        case inconclusive(reason: VerificationOutcome.InconclusiveReason)
        /// A human confirmed the item, whatever the camera did or did not see. `priorAssessment` is the
        /// non-supporting machine read the confirmation overrides, so a confirmation after a mismatch stays
        /// distinguishable from one after low-confidence evidence.
        case manuallyConfirmed(reason: String, observationCount: Int, priorAssessment: MachineAssessment?)
        /// A human abandoned the attempt.
        case cancelled(reason: String)

        /// The outcome this resolution reports, with the product attached.
        fileprivate func outcome(for productID: ProductID) -> VerificationOutcome {
            switch self {
            case let .machineSupported(agreementCount):
                .machineSupported(productID: productID, agreementCount: agreementCount)
            case let .flagMismatch(observedLabels):
                .flagMismatch(productID: productID, observedLabels: observedLabels)
            case let .inconclusive(reason):
                .inconclusive(productID: productID, reason: reason)
            case let .manuallyConfirmed(reason, observationCount, priorAssessment):
                .manuallyConfirmed(
                    productID: productID,
                    reason: reason,
                    observationCount: observationCount,
                    priorAssessment: priorAssessment
                )
            case let .cancelled(reason):
                .cancelled(productID: productID, reason: reason)
            }
        }
    }

    /// The machine read a human overrode. Only the reads that withhold support appear here: evidence that
    /// supported the item needs no override.
    public enum MachineAssessment: Codable, Equatable, Sendable {
        case flagMismatch(observedLabels: [String])
        case inconclusive(reason: VerificationOutcome.InconclusiveReason)
    }

    private enum CodingKeys: String, CodingKey {
        case id, productID, expectedLabel, openedAt, deadline, observations, resolution, isWindowClosed
    }

    public init(
        id: UUID = UUID(),
        productID: ProductID,
        expectedLabel: String,
        openedAt: Date,
        deadline: Date,
        observations: [CartObservation] = [],
        resolution: Resolution? = nil,
        isWindowClosed: Bool = false
    ) {
        self.id = id
        self.productID = productID
        self.expectedLabel = expectedLabel
        self.openedAt = openedAt
        self.deadline = deadline
        self.observations = observations
        self.resolution = resolution
        self.isWindowClosed = isWindowClosed
    }

    /// Decodes through the memberwise initializer, defaulting `isWindowClosed` for attempts written before the
    /// flag existed, and through `CartObservation`'s validating decoder for the observations.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            productID: try container.decode(ProductID.self, forKey: .productID),
            expectedLabel: try container.decode(String.self, forKey: .expectedLabel),
            openedAt: try container.decode(Date.self, forKey: .openedAt),
            deadline: try container.decode(Date.self, forKey: .deadline),
            observations: try container.decode([CartObservation].self, forKey: .observations),
            resolution: try container.decodeIfPresent(Resolution.self, forKey: .resolution),
            isWindowClosed: try container.decodeIfPresent(Bool.self, forKey: .isWindowClosed) ?? false
        )
    }

    /// True while the attempt ended on evidence the machine could not settle, so an operator still owes it a
    /// decision. Those attempts stay pending, and `manualConfirm` or `cancel` is the way out of every one of them.
    public var requiresHumanReview: Bool {
        switch resolution {
        case .flagMismatch, .inconclusive: true
        case .machineSupported, .manuallyConfirmed, .cancelled, nil: false
        }
    }

    /// The non-supporting machine read a human confirmation would override, or `nil` when the attempt holds no
    /// decision or one that already supported the item.
    fileprivate var overrideAssessment: MachineAssessment? {
        switch resolution {
        case let .flagMismatch(observedLabels): .flagMismatch(observedLabels: observedLabels)
        case let .inconclusive(reason): .inconclusive(reason: reason)
        case .machineSupported, .manuallyConfirmed, .cancelled, nil: nil
        }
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

    /// The same attempt carrying its decision.
    fileprivate func resolving(_ resolution: Resolution) -> VerificationAttempt {
        var copy = self
        copy.resolution = resolution
        return copy
    }

    /// The same attempt with its observation window latched shut.
    fileprivate func closingWindow() -> VerificationAttempt {
        var copy = self
        copy.isWindowClosed = true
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
    /// A human settled the attempt. `observationCount` is how many observations the attempt held when they did,
    /// so a confirmation of zero evidence stays distinguishable from one the camera backed up forever, and
    /// `priorAssessment` is the non-supporting machine read they overrode, so a confirmation after a mismatch
    /// stays distinguishable from one after low-confidence evidence.
    case manuallyConfirmed(
        productID: ProductID,
        reason: String,
        observationCount: Int,
        priorAssessment: VerificationAttempt.MachineAssessment?
    )
    case cancelled(productID: ProductID, reason: String)

    /// True when a human settled the attempt with no camera observation behind it, so the addition rests on the
    /// operator alone and any screen, receipt or log can say so plainly.
    public var confirmedWithoutEvidence: Bool {
        if case let .manuallyConfirmed(_, _, observationCount, _) = self { return observationCount == 0 }
        return false
    }

    /// Why an attempt ended without machine support. `timedOut` is the reason `expire` records at the deadline;
    /// the others let a caller name the conclusion it drew from the same observations.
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
    /// The attempt already reached a decision a human cannot reopen, so acting on it again is refused.
    case attemptAlreadyResolved
    /// The attempt's deadline has passed, so its observation window is shut.
    case attemptExpired
    /// No attempt is pending for the product this attempt claims to be.
    case noPendingAttempt
    /// Machine evidence arrived for an attempt that already reached a decision.
    case observationAfterResolution
    /// A pending attempt already exists for this product; one at a time is the whole point.
    case duplicatePendingAttempt
    /// A confidence outside `0...1` came from the model, a caller or stored JSON.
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

/// Owns the open attempts on this device: at most one pending attempt per product, and one decision per attempt.
///
/// Usage: a barcode scan calls `openAttempt`, the camera feeds `record`, and the returned outcome decides what
/// the caller may do next. A `nil` outcome means the attempt is still gathering evidence. When the machine cannot
/// vouch for the item it records that as a resolution and leaves the attempt with `requiresHumanReview`, so
/// `manualConfirm` and `cancel` always have a way to settle it. Nothing here mutates a cart.
///
/// ## Resolution rule
///
/// An attempt resolves `.machineSupported` only when at least `minimumAgreementCount` observations, each seen
/// within the last `maximumObservationAge` and each at or above `minimumConfidence`, agree on the attempt's
/// `expectedLabel`. If that many qualifying observations instead agree on a single different label, the attempt
/// resolves `.flagMismatch` and never `.machineSupported`. Anything else stays open until `expire` records
/// `.inconclusive(.timedOut)` at the deadline, and a caller may conclude `.insufficientAgreement`,
/// `.lowConfidence` or `.unsupportedLabel` earlier with `concludeInconclusive`.
///
/// Machine evidence is the only thing refused after a resolution: `.flagMismatch` and `.inconclusive` are
/// review-required rather than final, and `manualConfirm` or `cancel` settles them. `.machineSupported`,
/// `.manuallyConfirmed` and `.cancelled` are final and admit nothing further.
///
/// ## Clock
///
/// Every call takes `now` from the caller and treats it as the session clock, authoritative over the timestamps
/// inside observations: freshness is measured from it, and it decides whether a window is still open. Integration
/// must therefore pass one consistent clock source for a whole attempt. A `now` that jumps ahead past the deadline
/// closes that attempt's window for good, and one that arrives with a future timestamp does the same even if the
/// clock is later corrected.
public struct VerificationSession: Sendable {
    public let policy: VerificationPolicy

    /// The attempts that still owe a decision, keyed by the product they belong to: unresolved, or resolved and
    /// waiting for a human. A final resolution leaves this map.
    public private(set) var pending: [ProductID: VerificationAttempt]

    /// Attempts whose decision is final, so acting on a stale copy is reported instead of silently ignored. Unlike
    /// the shut-window latch, this tracks attempts that left `pending`, which a session cannot keep otherwise.
    private var closedAttemptIDs: Set<UUID>

    public init(policy: VerificationPolicy = .standard) {
        self.policy = policy
        pending = [:]
        closedAttemptIDs = []
    }

    /// Opens the observation window for one product, with its deadline `policy.attemptTimeout` after `now`.
    /// Throws `.duplicatePendingAttempt` while any attempt for the same product still owes a decision, including
    /// one waiting for human review.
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
    /// Returns the outcome that decided the attempt, or `nil` while it stays open. Throws
    /// `.observationAfterResolution` once any decision exists, `.attemptExpired` at or after the deadline, and
    /// `.noPendingAttempt` / `.agreedLabelMismatch` when `attempt` is not the pending one for its product.
    ///
    /// Recording past the deadline latches the window shut before throwing, so an item presented late has to be
    /// settled by `expire` or a human, never by evidence that arrives with an earlier clock.
    @discardableResult
    public mutating func record(
        observation: CartObservation,
        for attempt: VerificationAttempt,
        now: Date
    ) throws -> VerificationOutcome? {
        guard !closedAttemptIDs.contains(attempt.id) else { throw VerificationRejection.observationAfterResolution }
        guard let current = pending[attempt.productID], current.id == attempt.id else {
            throw VerificationRejection.noPendingAttempt
        }
        guard current.expectedLabel == attempt.expectedLabel else { throw VerificationRejection.agreedLabelMismatch }
        guard current.resolution == nil else { throw VerificationRejection.observationAfterResolution }
        guard !current.isWindowClosed, now < current.deadline else {
            pending[current.productID] = current.closingWindow()
            throw VerificationRejection.attemptExpired
        }

        let updated = current.appending(observation)
        guard let resolution = settledResolution(for: updated, now: now) else {
            pending[updated.productID] = updated
            return nil
        }
        return apply(resolution, to: updated)
    }

    /// Clears the observations gathered so far and reopens the observation window, returning the restarted
    /// attempt. The deadline is the original one, so a retried attempt still times out when the scan's window
    /// runs out. Throws `.attemptAlreadyResolved` once a decision exists, `.noPendingAttempt`, or `.attemptExpired`.
    public mutating func retry(attempt: VerificationAttempt, now: Date) throws -> VerificationAttempt {
        let current = try pendingAttempt(matching: attempt)
        guard current.resolution == nil else { throw VerificationRejection.attemptAlreadyResolved }
        guard !current.isWindowClosed, now < current.deadline else {
            pending[current.productID] = current.closingWindow()
            throw VerificationRejection.attemptExpired
        }
        let restarted = current.clearingObservations()
        pending[restarted.productID] = restarted
        return restarted
    }

    /// Abandons an attempt, recording why. Cancelling is valid at any point before a human decision is final,
    /// including after the deadline, because stopping a wrong scan should never be blocked.
    @discardableResult
    public mutating func cancel(attempt: VerificationAttempt, reason: String) throws -> VerificationOutcome {
        let current = try pendingAttempt(matching: attempt)
        return apply(.cancelled(reason: reason), to: current)
    }

    /// Resolves a human override, which is the documented escape hatch for every inconclusive or mismatched
    /// attempt: it is accepted while the attempt is unresolved or waiting for review, and refused once the
    /// decision is final.
    ///
    /// The reason is required and is carried into the outcome; a blank reason throws `.missingReason`. A
    /// confirmation with no observations is allowed, because a camera that sees nothing must not freeze the cart.
    /// That case is recorded as `.manuallyConfirmed(observationCount: 0)`, so nobody has to guess later whether
    /// the camera backed the addition up. When the attempt already carries a non-supporting machine read, that
    /// read travels into the outcome as `priorAssessment`, so a confirmation after a mismatch still says which
    /// labels the camera flagged. `now` reads the operator's clock; it never gates the confirmation, since an
    /// operator can still see the item after the deadline.
    ///
    /// The returned outcome is the only copy: a final resolution leaves `pending`, so callers that need an
    /// audit trail must retain or persist the outcome themselves.
    @discardableResult
    public mutating func manualConfirm(
        attempt: VerificationAttempt,
        reason: String,
        now: Date
    ) throws -> VerificationOutcome {
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw VerificationRejection.missingReason }
        let current = try pendingAttempt(matching: attempt)
        guard current.resolution == nil || current.requiresHumanReview else {
            throw VerificationRejection.attemptAlreadyResolved
        }
        return apply(
            .manuallyConfirmed(
                reason: trimmed,
                observationCount: current.observations.count,
                priorAssessment: current.overrideAssessment
            ),
            to: current
        )
    }

    /// Concludes an open attempt with an inconclusive reason the caller established from the same observations,
    /// for example because the labels the camera reported map to no product. The attempt then waits for review,
    /// exactly like a timeout, so the operator can still confirm or cancel it.
    ///
    /// Passing `.timedOut` is allowed and also closes the observation window; prefer `expire` for clock-driven
    /// timeouts. Throws `.attemptAlreadyResolved` once a decision exists.
    @discardableResult
    public mutating func concludeInconclusive(
        attempt: VerificationAttempt,
        reason: VerificationOutcome.InconclusiveReason
    ) throws -> VerificationOutcome {
        let current = try pendingAttempt(matching: attempt)
        guard current.resolution == nil else { throw VerificationRejection.attemptAlreadyResolved }
        let concluded = reason == .timedOut ? current.closingWindow() : current
        return apply(.inconclusive(reason: reason), to: concluded)
    }

    /// Records `.inconclusive(.timedOut)` for every open attempt whose deadline has passed, oldest deadline
    /// first, and returns those outcomes. A timed out attempt stays pending for human review, so a timeout never
    /// strands an item.
    ///
    /// Call it from a timer. Recording already refuses expired and resolved observations, so an unswept attempt
    /// cannot grow after its deadline.
    public mutating func expire(now: Date) -> [VerificationOutcome] {
        let due = pending.values
            .filter { $0.resolution == nil && now >= $0.deadline }
            .sorted { lhs, rhs in
                lhs.deadline == rhs.deadline ? lhs.productID.rawValue < rhs.productID.rawValue : lhs.deadline < rhs.deadline
            }
        return due.map { apply(.inconclusive(reason: .timedOut), to: $0.closingWindow()) }
    }

    // MARK: Resolution

    /// The decision the attempt has earned from the observations it holds, or `nil` while it is still open.
    private func settledResolution(
        for attempt: VerificationAttempt,
        now: Date
    ) -> VerificationAttempt.Resolution? {
        let recent = attempt.observations.filter { now.timeIntervalSince($0.observedAt) <= policy.maximumObservationAge }
        let confident = recent.filter { $0.confidence >= policy.minimumConfidence }

        let supporting = confident.filter { $0.label == attempt.expectedLabel }
        if supporting.count >= policy.minimumAgreementCount {
            return .machineSupported(agreementCount: supporting.count)
        }

        let dissenting = confident.filter { $0.label != attempt.expectedLabel }
        let agreedElsewhere = Dictionary(grouping: dissenting, by: \.label).values.contains {
            $0.count >= policy.minimumAgreementCount
        }
        guard agreedElsewhere else { return nil }
        return .flagMismatch(observedLabels: Set(dissenting.map(\.label)).sorted())
    }

    /// The pending attempt `attempt` refers to, rejecting anything whose decision is already final.
    private func pendingAttempt(matching attempt: VerificationAttempt) throws -> VerificationAttempt {
        guard !closedAttemptIDs.contains(attempt.id) else { throw VerificationRejection.attemptAlreadyResolved }
        guard let current = pending[attempt.productID], current.id == attempt.id else {
            throw VerificationRejection.noPendingAttempt
        }
        guard current.expectedLabel == attempt.expectedLabel else { throw VerificationRejection.agreedLabelMismatch }
        return current
    }

    /// Records `resolution` on the attempt: a review-required read stays pending for a human, a final one closes
    /// the attempt. Returns the outcome that decision reports.
    private mutating func apply(
        _ resolution: VerificationAttempt.Resolution,
        to attempt: VerificationAttempt
    ) -> VerificationOutcome {
        let resolved = attempt.resolving(resolution)
        if resolved.requiresHumanReview {
            pending[resolved.productID] = resolved
        } else {
            pending.removeValue(forKey: resolved.productID)
            closedAttemptIDs.insert(resolved.id)
        }
        return resolution.outcome(for: resolved.productID)
    }
}
