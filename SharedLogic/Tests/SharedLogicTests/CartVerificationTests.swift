import Foundation
import Testing
@testable import SharedLogic

private let indomie = ProductID("8998866200017")
private let openedAt = Date(timeIntervalSince1970: 1_000)

private func session() throws -> (VerificationSession, VerificationAttempt) {
    var session = VerificationSession()
    let attempt = try session.openAttempt(productID: indomie, expectedLabel: "indomie goreng", now: openedAt)
    return (session, attempt)
}

private func observation(
    _ label: String = "indomie goreng",
    confidence: Double = 0.9,
    at offset: TimeInterval
) throws -> CartObservation {
    try CartObservation(
        label: label,
        confidence: confidence,
        observedAt: openedAt.addingTimeInterval(offset),
        modelVersion: "yolo-v1"
    )
}

@Test func twoAgreeingObservationsResolveMachineSupported() throws {
    var (session, attempt) = try session()

    let first = try session.record(observation: observation(at: 0.2), for: attempt, now: openedAt.addingTimeInterval(0.2))
    #expect(first == nil)

    let second = try session.record(observation: observation(at: 0.6), for: attempt, now: openedAt.addingTimeInterval(0.6))
    #expect(second == .machineSupported(productID: indomie, agreementCount: 2))
    #expect(session.pending.isEmpty)
}

@Test func oneObservationLeavesTheAttemptPending() throws {
    var (session, attempt) = try session()

    let outcome = try session.record(observation: observation(at: 0.3), for: attempt, now: openedAt.addingTimeInterval(0.3))

    #expect(outcome == nil)
    #expect(session.pending[indomie]?.observations.count == 1)
    #expect(session.pending[indomie]?.resolution == nil)
    #expect(session.pending[indomie]?.deadline == attempt.deadline)
}

@Test func lowConfidenceObservationsStayPendingUntilTheDeadlineTimesOut() throws {
    var (session, attempt) = try session()

    let here = try session.record(
        observation: observation(confidence: 0.5, at: 0.3),
        for: attempt,
        now: openedAt.addingTimeInterval(0.3)
    )
    let there = try session.record(
        observation: observation(confidence: 0.79, at: 0.9),
        for: attempt,
        now: openedAt.addingTimeInterval(0.9)
    )

    #expect(here == nil)
    #expect(there == nil)
    #expect(session.pending[indomie]?.observations.count == 2)

    #expect(session.expire(now: attempt.deadline) == [.inconclusive(productID: indomie, reason: .timedOut)])
    #expect(session.pending[indomie]?.resolution == .inconclusive(reason: .timedOut))
    #expect(session.pending[indomie]?.requiresHumanReview == true)
    #expect(session.expire(now: attempt.deadline.addingTimeInterval(1)).isEmpty)
}

@Test func observationsAgreeingOnADifferentLabelResolveFlagMismatch() throws {
    var (session, attempt) = try session()

    _ = try session.record(
        observation: observation("aqua 600 ml", at: 0.2),
        for: attempt,
        now: openedAt.addingTimeInterval(0.2)
    )
    let outcome = try session.record(
        observation: observation("aqua 600 ml", at: 0.5),
        for: attempt,
        now: openedAt.addingTimeInterval(0.5)
    )

    #expect(outcome == .flagMismatch(productID: indomie, observedLabels: ["aqua 600 ml"]))
    #expect(outcome != .machineSupported(productID: indomie, agreementCount: 2))
    #expect(session.pending[indomie]?.resolution == .flagMismatch(observedLabels: ["aqua 600 ml"]))
    #expect(session.pending[indomie]?.requiresHumanReview == true)

    #expect(throws: VerificationRejection.observationAfterResolution) {
        _ = try session.record(
            observation: observation(at: 0.9),
            for: attempt,
            now: openedAt.addingTimeInterval(0.9)
        )
    }
}

@Test func observationsOlderThanMaximumObservationAgeDoNotCount() throws {
    var session = VerificationSession()
    let attempt = try session.openAttempt(productID: indomie, expectedLabel: "indomie goreng", now: openedAt)

    _ = try session.record(observation: observation(at: 0), for: attempt, now: openedAt)

    // At 2.5s the first sighting is past the two-second window, so the attempt still holds only one usable one.
    let staleOnly = try session.record(
        observation: observation(at: 2.5),
        for: attempt,
        now: openedAt.addingTimeInterval(2.5)
    )
    #expect(staleOnly == nil)

    let fresh = try session.record(
        observation: observation(at: 2.8),
        for: attempt,
        now: openedAt.addingTimeInterval(2.8)
    )
    #expect(fresh == .machineSupported(productID: indomie, agreementCount: 2))
}

@Test func retryClearsObservationsKeepsTheDeadlineAndRefusesAResolvedAttempt() throws {
    var session = VerificationSession()
    let attempt = try session.openAttempt(productID: indomie, expectedLabel: "indomie goreng", now: openedAt)
    _ = try session.record(observation: observation(at: 0.5), for: attempt, now: openedAt.addingTimeInterval(0.5))

    let restarted = try session.retry(attempt: attempt, now: openedAt.addingTimeInterval(1))
    #expect(restarted.observations.isEmpty)
    #expect(restarted.deadline == attempt.deadline)
    #expect(session.pending[indomie]?.observations.isEmpty == true)

    _ = try session.record(observation: observation(at: 3), for: restarted, now: openedAt.addingTimeInterval(3))
    let outcome = try session.record(
        observation: observation(at: 3.4),
        for: restarted,
        now: openedAt.addingTimeInterval(3.4)
    )
    #expect(outcome == .machineSupported(productID: indomie, agreementCount: 2))

    #expect(throws: VerificationRejection.attemptAlreadyResolved) {
        _ = try session.retry(attempt: restarted, now: openedAt.addingTimeInterval(4))
    }
}

@Test func manualConfirmationRequiresAReason() throws {
    var (session, attempt) = try session()

    #expect(throws: VerificationRejection.missingReason) {
        _ = try session.manualConfirm(attempt: attempt, reason: "   ", now: openedAt.addingTimeInterval(1))
    }
    #expect(session.pending[indomie]?.resolution == nil)
}

@Test func manualConfirmationAfterEvidenceRecordsTheObservationCount() throws {
    var (session, attempt) = try session()
    _ = try session.record(observation: observation(at: 0.2), for: attempt, now: openedAt.addingTimeInterval(0.2))

    let outcome = try session.manualConfirm(
        attempt: attempt,
        reason: "operator saw the sachet go in",
        now: openedAt.addingTimeInterval(1)
    )

    #expect(outcome == .manuallyConfirmed(
        productID: indomie,
        reason: "operator saw the sachet go in",
        observationCount: 1,
        priorAssessment: nil
    ))
    #expect(!outcome.confirmedWithoutEvidence)
    #expect(session.pending.isEmpty)
}

@Test func manualConfirmationWithNoEvidenceRecordsAZeroObservationCount() throws {
    var (session, attempt) = try session()

    let outcome = try session.manualConfirm(
        attempt: attempt,
        reason: "camera lens was covered",
        now: openedAt.addingTimeInterval(1)
    )

    #expect(outcome == .manuallyConfirmed(
        productID: indomie,
        reason: "camera lens was covered",
        observationCount: 0,
        priorAssessment: nil
    ))
    #expect(outcome.confirmedWithoutEvidence)
    #expect(session.pending.isEmpty)
}

@Test func mismatchStaysOpenForReviewUntilManualConfirmationSettlesIt() throws {
    var (session, attempt) = try session()
    _ = try session.record(
        observation: observation("aqua 600 ml", at: 0.2),
        for: attempt,
        now: openedAt.addingTimeInterval(0.2)
    )
    _ = try session.record(
        observation: observation("aqua 600 ml", at: 0.5),
        for: attempt,
        now: openedAt.addingTimeInterval(0.5)
    )

    let confirmed = try session.manualConfirm(
        attempt: attempt,
        reason: "operator checked the bag",
        now: openedAt.addingTimeInterval(1)
    )

    // The flagged labels survive the override: the outcome reports the mismatch the operator confirmed despite.
    #expect(confirmed == .manuallyConfirmed(
        productID: indomie,
        reason: "operator checked the bag",
        observationCount: 2,
        priorAssessment: .flagMismatch(observedLabels: ["aqua 600 ml"])
    ))
    #expect(session.pending.isEmpty)
}

@Test func expiredAttemptStaysOpenForManualConfirmation() throws {
    var (session, attempt) = try session()
    _ = try session.record(observation: observation(at: 0.3), for: attempt, now: openedAt.addingTimeInterval(0.3))

    #expect(session.expire(now: attempt.deadline) == [.inconclusive(productID: indomie, reason: .timedOut)])

    let confirmed = try session.manualConfirm(
        attempt: attempt,
        reason: "operator saw the item go in",
        now: attempt.deadline.addingTimeInterval(1)
    )

    #expect(confirmed == .manuallyConfirmed(
        productID: indomie,
        reason: "operator saw the item go in",
        observationCount: 1,
        priorAssessment: .inconclusive(reason: .timedOut)
    ))
    #expect(session.pending.isEmpty)
}

@Test func machineSupportedAttemptRefusesManualConfirmation() throws {
    var (session, attempt) = try session()
    _ = try session.record(observation: observation(at: 0.2), for: attempt, now: openedAt.addingTimeInterval(0.2))
    _ = try session.record(observation: observation(at: 0.5), for: attempt, now: openedAt.addingTimeInterval(0.5))

    #expect(throws: VerificationRejection.attemptAlreadyResolved) {
        _ = try session.manualConfirm(attempt: attempt, reason: "second opinion", now: openedAt.addingTimeInterval(1))
    }
}

@Test func cancelResolvesCancelledAndASecondResolutionIsRejected() throws {
    var (session, attempt) = try session()

    let outcome = try session.cancel(attempt: attempt, reason: "wrong product placed")
    #expect(outcome == .cancelled(productID: indomie, reason: "wrong product placed"))

    #expect(throws: VerificationRejection.attemptAlreadyResolved) {
        _ = try session.cancel(attempt: attempt, reason: "again")
    }
    #expect(throws: VerificationRejection.attemptAlreadyResolved) {
        _ = try session.manualConfirm(attempt: attempt, reason: "late correction", now: openedAt.addingTimeInterval(1))
    }
}

@Test func observationsRecordedAfterResolutionAreRejected() throws {
    var (session, attempt) = try session()
    _ = try session.record(observation: observation(at: 0.2), for: attempt, now: openedAt.addingTimeInterval(0.2))
    let outcome = try session.record(observation: observation(at: 0.4), for: attempt, now: openedAt.addingTimeInterval(0.4))
    #expect(outcome == .machineSupported(productID: indomie, agreementCount: 2))

    #expect(throws: VerificationRejection.observationAfterResolution) {
        _ = try session.record(
            observation: observation(at: 0.6),
            for: attempt,
            now: openedAt.addingTimeInterval(0.6)
        )
    }
    #expect(session.pending.isEmpty)
}

@Test func aSecondPendingAttemptForTheSameProductIsRejected() throws {
    var (session, attempt) = try session()

    #expect(throws: VerificationRejection.duplicatePendingAttempt) {
        _ = try session.openAttempt(productID: indomie, expectedLabel: "indomie goreng", now: openedAt.addingTimeInterval(1))
    }
    #expect(session.pending[indomie]?.id == attempt.id)

    _ = try session.cancel(attempt: attempt, reason: "rescanning")
    let reopened = try session.openAttempt(productID: indomie, expectedLabel: "indomie goreng", now: openedAt.addingTimeInterval(2))
    #expect(session.pending[indomie]?.id == reopened.id)
}

@Test func policyAcceptsItsDefaultsAndRejectsAnInvalidPolicy() throws {
    let defaults = try VerificationPolicy()
    #expect(defaults.minimumConfidence == 0.8)
    #expect(defaults.minimumAgreementCount == 2)
    #expect(defaults.maximumObservationAge == 2.0)
    #expect(defaults.attemptTimeout == 20.0)
    #expect(defaults.minimumAgreementCount == VerificationPolicy.standard.minimumAgreementCount)

    #expect(throws: VerificationRejection.invalidPolicy) {
        _ = try VerificationPolicy(minimumAgreementCount: 0)
    }
    #expect(throws: VerificationRejection.invalidPolicy) {
        _ = try VerificationPolicy(minimumConfidence: 1.5)
    }
    #expect(throws: VerificationRejection.invalidPolicy) {
        _ = try VerificationPolicy(maximumObservationAge: -1)
    }
}

@Test func anAttemptPastItsDeadlineRejectsFurtherObservations() throws {
    var session = VerificationSession()
    let attempt = try session.openAttempt(productID: indomie, expectedLabel: "indomie goreng", now: openedAt)

    #expect(throws: VerificationRejection.attemptExpired) {
        _ = try session.record(
            observation: observation(at: 20),
            for: attempt,
            now: openedAt.addingTimeInterval(20)
        )
    }
    #expect(session.pending[indomie]?.observations.isEmpty == true)
}

@Test func aClosedObservationWindowRefusesEvidenceEvenWithAnEarlierClock() throws {
    var session = VerificationSession()
    let attempt = try session.openAttempt(productID: indomie, expectedLabel: "indomie goreng", now: openedAt)
    _ = try session.record(observation: observation(at: 0.2), for: attempt, now: openedAt.addingTimeInterval(0.2))

    #expect(throws: VerificationRejection.attemptExpired) {
        _ = try session.record(
            observation: observation(at: 21),
            for: attempt,
            now: openedAt.addingTimeInterval(21)
        )
    }

    // The window stays shut: an earlier clock cannot turn stale evidence into a machine-supported addition.
    #expect(throws: VerificationRejection.attemptExpired) {
        _ = try session.record(
            observation: observation(at: 0.4),
            for: attempt,
            now: openedAt.addingTimeInterval(0.4)
        )
    }
    #expect(session.pending[indomie]?.observations.count == 1)
    #expect(session.pending[indomie]?.resolution == nil)
    #expect(session.pending[indomie]?.isWindowClosed == true)
}

@Test(arguments: [
    VerificationOutcome.InconclusiveReason.insufficientAgreement,
    .lowConfidence,
    .unsupportedLabel,
])
func concludeInconclusiveRecordsEachCallerReason(reason: VerificationOutcome.InconclusiveReason) throws {
    var (session, attempt) = try session()

    let outcome = try session.concludeInconclusive(attempt: attempt, reason: reason)

    #expect(outcome == .inconclusive(productID: indomie, reason: reason))
    #expect(session.pending[indomie]?.resolution == .inconclusive(reason: reason))
    #expect(session.pending[indomie]?.requiresHumanReview == true)

    let confirmed = try session.manualConfirm(attempt: attempt, reason: "operator decided", now: openedAt.addingTimeInterval(1))
    #expect(confirmed == .manuallyConfirmed(
        productID: indomie,
        reason: "operator decided",
        observationCount: 0,
        priorAssessment: .inconclusive(reason: reason)
    ))
    #expect(session.pending.isEmpty)
}

@Test func concludingAnAlreadySupportedAttemptIsRejected() throws {
    var (session, attempt) = try session()
    _ = try session.record(observation: observation(at: 0.2), for: attempt, now: openedAt.addingTimeInterval(0.2))
    _ = try session.record(observation: observation(at: 0.5), for: attempt, now: openedAt.addingTimeInterval(0.5))

    #expect(throws: VerificationRejection.attemptAlreadyResolved) {
        _ = try session.concludeInconclusive(attempt: attempt, reason: .lowConfidence)
    }
}

@Test func decodingRejectsAnOutOfRangeConfidence() throws {
    let json = Data(
        #"{"label":"indomie goreng","confidence":100,"observedAt":0,"modelVersion":"yolo-v1"}"#.utf8
    )

    #expect(throws: VerificationRejection.invalidConfidence) {
        _ = try JSONDecoder().decode(CartObservation.self, from: json)
    }
}

@Test func observationSurvivesEncodingAndDecoding() throws {
    let original = try observation(at: 1.5)

    let decoded = try JSONDecoder().decode(CartObservation.self, from: JSONEncoder().encode(original))

    #expect(decoded == original)
}

@Test func aClosedObservationWindowBelongsToItsAttemptOnly() throws {
    var session = VerificationSession()
    let first = try session.openAttempt(productID: indomie, expectedLabel: "indomie goreng", now: openedAt)

    #expect(throws: VerificationRejection.attemptExpired) {
        _ = try session.record(
            observation: observation(at: 21),
            for: first,
            now: openedAt.addingTimeInterval(21)
        )
    }
    #expect(session.pending[indomie]?.isWindowClosed == true)
    _ = try session.manualConfirm(attempt: first, reason: "operator saw the item go in", now: openedAt.addingTimeInterval(22))

    // The latch died with the first attempt: a later scan for the same product opens its own window.
    let second = try session.openAttempt(productID: indomie, expectedLabel: "indomie goreng", now: openedAt.addingTimeInterval(30))
    #expect(second.isWindowClosed == false)
    _ = try session.record(
        observation: observation(at: 30.2),
        for: second,
        now: openedAt.addingTimeInterval(30.2)
    )
    let supported = try session.record(
        observation: observation(at: 30.5),
        for: second,
        now: openedAt.addingTimeInterval(30.5)
    )
    #expect(supported == .machineSupported(productID: indomie, agreementCount: 2))
}

@Test func attemptSurvivesEncodingAndDecoding() throws {
    var (session, attempt) = try session()
    _ = try session.record(
        observation: observation("aqua 600 ml", at: 0.2),
        for: attempt,
        now: openedAt.addingTimeInterval(0.2)
    )
    _ = try session.record(
        observation: observation("aqua 600 ml", at: 0.5),
        for: attempt,
        now: openedAt.addingTimeInterval(0.5)
    )
    let stored = try #require(session.pending[indomie])

    let decoded = try JSONDecoder().decode(VerificationAttempt.self, from: JSONEncoder().encode(stored))

    #expect(decoded == stored)
}
