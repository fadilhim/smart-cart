import Foundation
import Testing
@testable import SharedLogic

private struct PairingFixture {
    let now = Date(timeIntervalSince1970: 1_000)
    let sessionID = UUID()
    let peerID = UUID()
    let cartID = UUID()
    let challenge = Data(repeating: 7, count: 32)

    func hello(_ invitation: PairingInvitation, peerID: UUID? = nil) throws -> CartHello {
        try PairingProof.make(invitation: invitation, peerID: peerID ?? self.peerID, sessionID: sessionID, challenge: challenge)
    }
}

@Test func invitationExpires() throws {
    let f = PairingFixture()
    var store = PairingInvitationStore(sessionID: f.sessionID)
    let invitation = store.issue(cartPeerID: f.cartID, now: f.now)
    let hello = try f.hello(invitation)
    #expect(invitation.secret.count == 32)
    #expect(throws: PairingError.expired) { try store.consume(hello, now: f.now.addingTimeInterval(90)) }
}

@Test func invitationCannotBeReused() throws {
    let f = PairingFixture()
    var store = PairingInvitationStore(sessionID: f.sessionID)
    let hello = try f.hello(store.issue(cartPeerID: f.cartID, now: f.now))
    try store.consume(hello, now: f.now)
    #expect(throws: PairingError.reused) { try store.consume(hello, now: f.now) }
}

@Test func revokedInvitationRejected() throws {
    let f = PairingFixture()
    var store = PairingInvitationStore(sessionID: f.sessionID)
    let hello = try f.hello(store.issue(cartPeerID: f.cartID, now: f.now))
    store.revoke()
    #expect(throws: PairingError.revoked) { try store.consume(hello, now: f.now) }
}

@Test func wrongSecretRejected() throws {
    let f = PairingFixture()
    var store = PairingInvitationStore(sessionID: f.sessionID)
    let invitation = store.issue(cartPeerID: f.cartID, now: f.now)
    let wrong = PairingInvitation(invitationID: invitation.invitationID, cartPeerID: invitation.cartPeerID, secret: Data(repeating: 0, count: 32), issuedAt: invitation.issuedAt, expiresAt: invitation.expiresAt)
    let hello = try f.hello(wrong)
    #expect(throws: PairingError.unauthorized) { try store.consume(hello, now: f.now) }
}

@Test func secondDeviceRejected() throws {
    let f = PairingFixture()
    var store = PairingInvitationStore(sessionID: f.sessionID, boundPeerID: f.peerID)
    let hello = try f.hello(store.issue(cartPeerID: f.cartID, now: f.now), peerID: UUID())
    #expect(throws: PairingError.unauthorized) { try store.consume(hello, now: f.now) }
}

@Test func boundPeerProofAccepted() throws {
    let f = PairingFixture()
    var store = PairingInvitationStore(sessionID: f.sessionID, boundPeerID: f.peerID)
    let hello = try f.hello(store.issue(cartPeerID: f.cartID, now: f.now))
    try store.consume(hello, now: f.now)
    #expect(store.boundPeerID == f.peerID)
}
