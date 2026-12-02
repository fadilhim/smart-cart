//
//  VerificationCoordinator.swift
//  cart_device
//

import Combine
import Foundation
import SwiftData
import SharedLogic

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
@MainActor
final class VerificationCoordinator: ObservableObject {
    /// The attempt waiting for a human decision. Set for `.flagMismatch` and `.inconclusive`, cleared as soon as
    /// the attempt is settled. While it is set the cart list is replaced by the review panel.
    @Published private(set) var pendingReview: VerificationAttempt?
    /// One line for the scan column: what the last route did, including why the cart did not change.
    @Published private(set) var statusMessage = ""
    /// The last outcome the core reported, kept for the screen and for logging.
    @Published private(set) var lastOutcome: VerificationOutcome?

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

    init(cartManager: CartManager) {
        self.cartManager = cartManager
    }

    // MARK: - Attempt lifecycle

    /// Opens an attempt for a product the barcode scan matched. An attempt still open is abandoned first, because
    /// the core allows one attempt per product and a new scan means the operator moved on.
    func begin(productID: ProductID, expectedLabel: String) {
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
                route(outcome)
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
            route(outcome)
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
            route(outcome)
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
    /// false keeps the outcome off `lastOutcome`, for a call the screen has no state change to make for.
    private func route(_ outcome: VerificationOutcome, publishing: Bool = true) {
        // Provenance first: a final resolution leaves the session, so the row written here is the only record.
        let note = persist(outcome)
        provenanceNote = note
        if publishing { lastOutcome = outcome }

        switch outcome {
        case let .machineSupported(productID, _):
            finishAttempt()
            statusMessage = addToCart(productID: productID, source: .barcodeScan, note: note)
        case let .manuallyConfirmed(productID, _, _, _):
            finishAttempt()
            statusMessage = addToCart(productID: productID, source: .manualCorrection, note: note)
        case let .flagMismatch(productID, _):
            pendingReview = session.pending[productID]
            statusMessage = withProvenanceNote("Not added yet: the camera saw a different item.", note)
            refreshExpiryTimer()
        case let .inconclusive(productID, reason):
            pendingReview = session.pending[productID]
            statusMessage = withProvenanceNote("Not added yet: the camera saw nothing usable (\(Self.describe(reason))).", note)
            refreshExpiryTimer()
        case .cancelled:
            finishAttempt()
            statusMessage = withProvenanceNote("Scan cancelled. Nothing was added.", note)
        }
    }

    /// One unit through the cart's writer. The only cart write in this file.
    private func addToCart(productID: ProductID, source: CartCommandSource, note: String?) -> String {
        let result = cartManager.applyCartCommand(.add(productID: productID, quantity: 1, source: source))
        guard result.isPersisted else {
            // The attempt is settled either way; the scan line says why the cart did not change.
            cartManager.cartErrorMessage = result.failureMessage
            return withProvenanceNote(result.failureMessage, note)
        }
        return withProvenanceNote("Item added to the cart.", note)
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
            route(try session.cancel(attempt: attempt, reason: reason), publishing: publishing)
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

    /// The last failure to record an outcome, cleared by the next successful write. Surfaced on the scan message
    /// and never blocking: the cart still changes when the machine or the operator says it should.
    private var provenanceNote: String?

    /// Writes the outcome before anything acts on it, so a crash between the write and the cart command leaves
    /// evidence of the decision. Returns the line to show when the write failed.
    private func persist(_ outcome: VerificationOutcome) -> String? {
        guard let modelContext = cartManager.modelContext else {
            print("VERIFICATION WARNING: no model context, outcome not recorded.")
            return "Verification record not saved."
        }
        do {
            modelContext.insert(try PersistedVerificationOutcome(outcome: outcome))
            try modelContext.save()
            return nil
        } catch {
            print("VERIFICATION ERROR: could not record \(outcome.caseName): \(error)")
            return "Verification record not saved."
        }
    }

    private func withProvenanceNote(_ text: String, _ note: String?) -> String {
        guard let note else { return text }
        return "\(text) \(note)"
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
