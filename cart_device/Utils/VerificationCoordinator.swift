//
//  VerificationCoordinator.swift
//  cart_device
//

import Combine
import Foundation
import SwiftData
import SharedLogic

/// One settlement, given its own identity by `VerificationCoordinator`.
///
/// An equatable outcome is not an event. Two machine-supported scans of the same product produce byte-identical
/// `VerificationOutcome` values, so a screen driven off equality would swallow the second one and stay on the
/// item with the camera already gone. The `id` is what makes each settlement observable exactly once.
struct VerificationSettlement: Equatable, Identifiable {
    let id: UUID
    let outcome: VerificationOutcome

    init(_ outcome: VerificationOutcome) {
        self.id = UUID()
        self.outcome = outcome
    }
}

/// Ties the verification core to the cart screen: a barcode scan opens an attempt, the rear camera feeds it
/// observations, and the outcome is the only thing allowed to change the cart.
///
/// ## Routing
///
/// | outcome | cart | screen |
/// | --- | --- | --- |
/// | `.machineSupported` | one unit added, source `.barcodeScan` | back to scanning |
/// | `.manuallyConfirmed` | one unit added, source `.manualCorrection` | back to scanning |
/// | `.flagMismatch` | untouched | review panel, attempt stays open for a human |
/// | `.inconclusive` | untouched | review panel, attempt stays open for a human |
/// | `.cancelled` | untouched | back to scanning |
///
/// **A review-required attempt never mutates the cart.** `.flagMismatch` and `.inconclusive` (a timeout is one of
/// those) leave the cart exactly as it was, and only `retryCamera`, `confirmManually` or `cancel` settle them.
///
/// ## Provenance
///
/// Every settlement tries to write a `PersistedVerificationOutcome` first, but that write is not a precondition:
/// a shopper must not be stopped because an audit row could not be written. A failed write waits in
/// `unsavedOutcomes` and is retried on the next command, when the review panel appears and when the app leaves the
/// foreground; `unsavedRecordsMessage` keeps saying what is still missing until the rows exist. Nothing here reports
/// a record as saved before the store has it.
@MainActor
final class VerificationCoordinator: ObservableObject {
    /// The attempt waiting for a human decision. Set for `.flagMismatch` and `.inconclusive`, cleared as soon as
    /// the attempt is settled. While it is set the cart list is replaced by the review panel.
    @Published private(set) var pendingReview: VerificationAttempt?
    /// One line for the scan column: what the last route did, including why the cart did not change.
    @Published private(set) var statusMessage = ""
    /// The last settlement, as an event. Screens watch this instead of the outcome value: see `VerificationSettlement`.
    @Published private(set) var lastSettlement: VerificationSettlement?
    /// True while a settled outcome exists only in memory. The screens show it until the row lands.
    /// What the scan column says about provenance that is not in the store, or nil when everything landed. Counts
    /// what is actually waiting plus what a full queue had to drop, so the line never claims more or less. Published
    /// as one value because it is the only thing screens read about the queue.
    @Published private(set) var unsavedRecordsMessage: String?

    /// The last settlement's outcome, for reading. Never use it to detect a settlement: it repeats.
    var lastOutcome: VerificationOutcome? { lastSettlement?.outcome }

    /// The thresholds the core judges evidence with. The review panel reads the confidence floor from here so its
    /// evidence line and the decision it explains cannot disagree.
    var policy: VerificationPolicy { session.policy }

    /// Which model produced an observation. Stored with every observation so stored outcomes stay attributable.
    private static let modelVersion = "SKUDetector2"
    private static let expiryInterval: TimeInterval = 1.0

    private let cartManager: CartManager
    private var session = VerificationSession()
    /// The product whose attempt is open or waiting for review; the session holds the attempt itself.
    private var activeProductID: ProductID?
    private var expiryTimer: Timer?
    /// Outcomes the store refused, oldest first. In memory only: this is the gap between the decision and its row.
    private var unsavedOutcomes: [UnsavedOutcome] = []
    /// How many outcomes a full queue dropped. Surfaced with the same warning, because a dropped record is a
    /// missing record and silence about it would be a lie.
    private var droppedUnsavedRecords = 0

    /// The queue is bounded so a stuck store cannot grow it without limit, and a retry writes at most one batch,
    /// so a backlog cannot hold up the cart screen.
    private static let unsavedCapacity = 200
    private static let flushBatch = 20

    /// One outcome waiting for its row. `persistenceID` is created once, here, so every retry addresses the same
    /// row; `attemptID` and `reason` say which attempt it came from and why it could not be written.
    private struct UnsavedOutcome: Identifiable {
        let persistenceID: UUID
        let attemptID: UUID
        let outcome: VerificationOutcome
        let reason: String

        var id: UUID { persistenceID }
    }

    init(cartManager: CartManager) {
        self.cartManager = cartManager
    }

    /// True while an attempt is open or waiting for review, so a rebuilt screen can resume the phase it belongs in.
    var isAttemptActive: Bool { currentAttempt != nil }

    // MARK: - Attempt lifecycle

    /// Opens an attempt for a product the barcode scan matched. An attempt still open is abandoned first, because
    /// the core allows one attempt per product and a new scan means the operator moved on.
    func begin(productID: ProductID, expectedLabel: String) {
        // A scan is also the next command, so it is one of the places the provenance queue gets another chance.
        flushUnsavedOutcomes()
        abandonCurrentAttempt(reason: "superseded by a new scan", publishing: false)
        do {
            let attempt = try session.openAttempt(
                productID: productID,
                // Detector labels are lowercase, so the label the evidence is compared against is too.
                expectedLabel: expectedLabel.lowercased(),
                now: Date()
            )
            activeProductID = attempt.productID
            pendingReview = nil
            statusMessage = "Camera is checking this item"
            refreshExpiryTimer()
        } catch {
            statusMessage = "Could not start verification (\(error))."
        }
    }

    /// One camera detection. Nothing here touches the cart: an observation is evidence, and the core decides what
    /// it supports.
    func record(label: String, confidence: Double, at observedAt: Date) {
        guard let attempt = currentAttempt, attempt.resolution == nil else { return }
        let observation: CartObservation
        do {
            observation = try CartObservation(
                label: label,
                confidence: confidence,
                observedAt: observedAt,
                modelVersion: Self.modelVersion
            )
        } catch {
            // A confidence outside 0...1 is a model fault, not evidence.
            print("VERIFICATION WARNING: dropped observation '\(label)' at \(confidence).")
            return
        }
        do {
            if let outcome = try session.record(observation: observation, for: attempt, now: Date()) {
                route(outcome, attemptID: attempt.id)
            }
        } catch {
            // Refused: the window is shut or the attempt is already decided. The expiry sweep or the operator
            // settles it, so a late detection costs nothing.
            print("VERIFICATION WARNING: observation '\(label)' refused (\(error)).")
        }
    }

    /// The camera could not settle the item, so the attempt is abandoned and a fresh one opens for the same
    /// product with a full window. The abandoned attempt is recorded, because retrying after a mismatch is a real
    /// decision path and not a silent reset.
    ///
    /// The abandonment is not published as the last outcome: the screen stays on the item being verified, so it
    /// must not fall back to barcode scanning between the two calls.
    func retryCamera() {
        guard let attempt = currentAttempt else { return }
        let productID = attempt.productID
        let expectedLabel = attempt.expectedLabel
        abandonCurrentAttempt(reason: "camera retried after \(Self.describe(attempt.resolution))", publishing: false)
        begin(productID: productID, expectedLabel: expectedLabel)
    }

    /// Abandons the attempt. Valid at any point, including after a mismatch or a timeout, because stopping a wrong
    /// scan must never be blocked. The scan column says the item was not added; `route` writes that message.
    func cancel(reason: String) {
        abandonCurrentAttempt(reason: reason)
    }

    /// The operator's override, the documented way out of every review. It always carries a concrete reason
    /// describing what the camera did or did not show, so a confirmation after a mismatch stays distinguishable
    /// from one with no evidence at all.
    func confirmManually() {
        guard let attempt = currentAttempt else { return }
        do {
            let outcome = try session.manualConfirm(
                attempt: attempt,
                reason: Self.confirmationReason(for: attempt),
                now: Date()
            )
            route(outcome, attemptID: attempt.id)
        } catch {
            statusMessage = "Could not confirm the item (\(error))."
        }
    }

    // MARK: - Expiry

    /// Sweeps the session's deadlines. A timeout is `.inconclusive(.timedOut)`, which leaves the attempt waiting
    /// for a human rather than stranding the item.
    private func expireNow() {
        guard let attempt = currentAttempt else {
            stopExpiryTimer()
            return
        }
        guard attempt.resolution == nil else {
            // A resolved attempt is waiting for a human, not for the clock, so the sweep has nothing left to do.
            stopExpiryTimer()
            return
        }
        for outcome in session.expire(now: Date()) {
            route(outcome, attemptID: attempt.id)
        }
    }

    /// Runs the sweep only while an unresolved attempt exists: once a decision is in, no clock can change it.
    private func refreshExpiryTimer() {
        guard let attempt = currentAttempt, attempt.resolution == nil else {
            stopExpiryTimer()
            return
        }
        guard expiryTimer == nil else { return }
        // The timer runs on the main run loop, so the sweep is on the actor it already needs to be on.
        let timer = Timer(timeInterval: Self.expiryInterval, repeats: true) { _ in
            MainActor.assumeIsolated { self.expireNow() }
        }
        RunLoop.main.add(timer, forMode: .common)
        expiryTimer = timer
    }

    private func stopExpiryTimer() {
        expiryTimer?.invalidate()
        expiryTimer = nil
    }

    // MARK: - Routing

    /// The only place a cart mutation is triggered, and the only place a review is put on screen. `publishing`
    /// false keeps the settlement off `lastSettlement`, for a call the screen has no state change to make for.
    private func route(_ outcome: VerificationOutcome, attemptID: UUID, publishing: Bool = true) {
        // Earlier failures get their retry here, because a settlement is the next command. The new outcome is then
        // attempted before anything acts on it, but the cart does not wait for it: a store failure only moves the
        // outcome into the queue and raises `unsavedRecordsMessage`.
        flushUnsavedOutcomes()
        record(outcome, attemptID: attemptID)
        if publishing { lastSettlement = VerificationSettlement(outcome) }

        switch outcome {
        case let .machineSupported(productID, _):
            finishAttempt()
            statusMessage = addToCart(productID: productID, source: .barcodeScan)
        case let .manuallyConfirmed(productID, _, _, _):
            finishAttempt()
            statusMessage = addToCart(productID: productID, source: .manualCorrection)
        case let .flagMismatch(productID, _):
            pendingReview = session.pending[productID]
            statusMessage = "Not added yet: the camera saw a different item."
            refreshExpiryTimer()
        case let .inconclusive(productID, reason):
            pendingReview = session.pending[productID]
            statusMessage = "Not added yet: the camera saw nothing usable (\(Self.describe(reason)))."
            refreshExpiryTimer()
        case .cancelled:
            finishAttempt()
            statusMessage = "Scan cancelled. Nothing was added."
        }
    }

    /// One unit through the cart's writer. The only cart write in this file.
    private func addToCart(productID: ProductID, source: CartCommandSource) -> String {
        let result = cartManager.applyCartCommand(.add(productID: productID, quantity: 1, source: source))
        guard result.isPersisted else {
            // The attempt is settled either way; the scan line says why the cart did not change.
            cartManager.cartErrorMessage = result.failureMessage
            return result.failureMessage
        }
        return "Item added to the cart."
    }

    /// The attempt is settled and leaves the screen, whatever settled it.
    private func finishAttempt() {
        activeProductID = nil
        pendingReview = nil
        stopExpiryTimer()
    }

    /// Cancels the attempt the screen is showing, through the session so the outcome is routed and recorded.
    /// `publishing` is false only for an abandonment that a new attempt immediately replaces.
    private func abandonCurrentAttempt(reason: String, publishing: Bool = true) {
        guard let attempt = currentAttempt else { return }
        do {
            route(try session.cancel(attempt: attempt, reason: reason), attemptID: attempt.id, publishing: publishing)
        } catch {
            // The core refuses only an attempt it no longer holds, so there is nothing left to settle.
            print("VERIFICATION WARNING: could not cancel the attempt (\(error)).")
            finishAttempt()
        }
    }

    /// The attempt this screen owns: unresolved, or resolved and waiting for a human.
    private var currentAttempt: VerificationAttempt? {
        guard let activeProductID else { return nil }
        return session.pending[activeProductID]
    }

    // MARK: - Provenance

    /// Tries to write one outcome and queues it when the store refuses. Nothing blocks on this: the cart still
    /// changes when the machine or the operator says it should, and `unsavedRecordsMessage` says the row is missing.
    private func record(_ outcome: VerificationOutcome, attemptID: UUID) {
        let persistenceID = UUID()
        if let failure = write(outcome, persistenceID: persistenceID, attemptID: attemptID) {
            unsavedOutcomes.append(UnsavedOutcome(
                persistenceID: persistenceID,
                attemptID: attemptID,
                outcome: outcome,
                reason: failure
            ))
            if unsavedOutcomes.count > Self.unsavedCapacity {
                // The newest decision is the one an operator is most likely to need, so the oldest goes and the
                // drop is counted out loud.
                unsavedOutcomes.removeFirst(unsavedOutcomes.count - Self.unsavedCapacity)
                droppedUnsavedRecords += 1
            }
        }
        publishUnsavedState()
    }

    /// Writes a row for one outcome, idempotently: the row is looked up by its stable id first, and a failed insert
    /// is removed again so it can never ride along on somebody else's save of the shared context.
    ///
    /// Returns why the row could not be written, or nil once the store has it.
    private func write(_ outcome: VerificationOutcome, persistenceID: UUID, attemptID: UUID) -> String? {
        guard let modelContext = cartManager.modelContext else { return "the cart has no model context yet" }
        do {
            let existing = FetchDescriptor<PersistedVerificationOutcome>(
                predicate: #Predicate { $0.id == persistenceID }
            )
            guard try modelContext.fetch(existing).isEmpty else { return nil }

            let row = try PersistedVerificationOutcome(id: persistenceID, outcome: outcome)
            modelContext.insert(row)
            do {
                try modelContext.save()
            } catch {
                modelContext.delete(row)
                throw error
            }
            return nil
        } catch {
            print("VERIFICATION WARNING: outcome '\(outcome.caseName)' for attempt \(attemptID) not recorded: \(error)")
            return "\(error)"
        }
    }

    /// Retries a bounded batch of the outcomes the store refused, keeping the ones that fail again. Failures move
    /// to the back so one stubborn row cannot starve the rest; the store order comes from `recordedAt`.
    ///
    /// Called on the next command, when the review panel appears and when the app goes to the background: the
    /// queue only lives in memory, so those are the moments it can still be written.
    func flushUnsavedOutcomes() {
        guard !unsavedOutcomes.isEmpty else { return }
        let batch = unsavedOutcomes.prefix(Self.flushBatch)
        let remainder = unsavedOutcomes.dropFirst(batch.count)
        var failed: [UnsavedOutcome] = []
        for entry in batch {
            if let failure = write(entry.outcome, persistenceID: entry.persistenceID, attemptID: entry.attemptID) {
                print("VERIFICATION WARNING: retry failed for '\(entry.outcome.caseName)': \(failure) (first: \(entry.reason))")
                failed.append(entry)
            }
        }
        unsavedOutcomes = Array(remainder) + failed
        publishUnsavedState()
    }

    private func publishUnsavedState() {
        let waiting = unsavedOutcomes.count
        let dropped = droppedUnsavedRecords
        if waiting == 0 && dropped == 0 {
            unsavedRecordsMessage = nil
            return
        }
        var parts: [String] = []
        if waiting > 0 {
            parts.append("\(waiting) verification record\(waiting == 1 ? "" : "s") not saved")
        }
        if dropped > 0 {
            parts.append("\(dropped) dropped")
        }
        unsavedRecordsMessage = parts.joined(separator: ", ")
    }

    // MARK: - Wording

    /// What a human decided the camera's read was. The reason is stored with the outcome, and no free text is
    /// collected, so confirmations stay comparable.
    private static func confirmationReason(for attempt: VerificationAttempt) -> String {
        switch attempt.resolution {
        case .flagMismatch:
            "confirmed after camera mismatch"
        case .inconclusive(let reason):
            "confirmed after inconclusive camera evidence (\(describe(reason)))"
        case nil:
            attempt.observations.isEmpty ? "confirmed with no camera evidence" : "confirmed before the camera settled"
        case .machineSupported, .manuallyConfirmed, .cancelled:
            "confirmed manually"
        }
    }

    private static func describe(_ resolution: VerificationAttempt.Resolution?) -> String {
        switch resolution {
        case .machineSupported(let agreementCount): "agreement on \(agreementCount) observations"
        case .flagMismatch(let observedLabels): "labels \(observedLabels.joined(separator: ", "))"
        case .inconclusive(let reason): describe(reason)
        case .manuallyConfirmed(let reason, _, _): reason
        case .cancelled(let reason): reason
        case nil: "no decision yet"
        }
    }

    private static func describe(_ reason: VerificationOutcome.InconclusiveReason) -> String {
        switch reason {
        case .timedOut: "timed out"
        case .insufficientAgreement: "insufficient agreement"
        case .lowConfidence: "low confidence"
        case .unsupportedLabel: "unsupported label"
        }
    }
}
