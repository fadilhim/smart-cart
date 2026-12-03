import Foundation
import Testing
@testable import SharedLogic

private struct PairingFixture {
    let now = Date(timeIntervalSince1970: 1_000)
    let sessionID = UUID()
    let peerID = UUID()
    let cartID = UUID()
    let challenge = Data(repeating: 7, count: 32)
    let cartSalt = Data(repeating: 8, count: 32)

    func hello(_ invitation: PairingInvitation, peerID: UUID? = nil, secret: Data? = nil) throws -> CartHello {
        try PairingProof.make(secret: secret ?? invitation.secret, peerID: peerID ?? self.peerID, invitationID: invitation.invitationID, cartPeerID: invitation.cartPeerID, sessionID: sessionID, challenge: challenge, cartSalt: cartSalt, phoneSalt: Data(repeating: 9, count: 32))
    }
}

@Test func invitationExpires() throws {
    let f = PairingFixture()
    var store = PairingInvitationStore(sessionID: f.sessionID)
    let invitation = store.issue(cartPeerID: f.cartID, now: f.now)
    let hello = try f.hello(invitation)
    #expect(invitation.secret.count == 32)
    #expect(throws: PairingError.expired) { try store.consume(hello, cartSalt: f.cartSalt, now: f.now.addingTimeInterval(90)) }
}

@Test func invitationCannotBeReused() throws {
    let f = PairingFixture()
    var store = PairingInvitationStore(sessionID: f.sessionID)
    let hello = try f.hello(store.issue(cartPeerID: f.cartID, now: f.now))
    try store.consume(hello, cartSalt: f.cartSalt, now: f.now)
    #expect(throws: PairingError.reused) { try store.consume(hello, cartSalt: f.cartSalt, now: f.now) }
}

@Test func revokedInvitationRejected() throws {
    let f = PairingFixture()
    var store = PairingInvitationStore(sessionID: f.sessionID)
    let hello = try f.hello(store.issue(cartPeerID: f.cartID, now: f.now))
    store.revoke()
    #expect(throws: PairingError.revoked) { try store.consume(hello, cartSalt: f.cartSalt, now: f.now) }
}

@Test func wrongSecretRejected() throws {
    let f = PairingFixture()
    var store = PairingInvitationStore(sessionID: f.sessionID)
    let hello = try f.hello(store.issue(cartPeerID: f.cartID, now: f.now), secret: Data(repeating: 0, count: 32))
    #expect(throws: PairingError.unauthorized) { try store.consume(hello, cartSalt: f.cartSalt, now: f.now) }
}

@Test func wrongCartSaltRejected() throws {
    let f = PairingFixture()
    var store = PairingInvitationStore(sessionID: f.sessionID)
    let hello = try f.hello(store.issue(cartPeerID: f.cartID, now: f.now))
    #expect(throws: PairingError.unauthorized) { try store.consume(hello, cartSalt: Data(repeating: 1, count: 32), now: f.now) }
}

@Test func secondDeviceRejected() throws {
    let f = PairingFixture()
    var store = PairingInvitationStore(sessionID: f.sessionID, boundPeerID: f.peerID)
    let hello = try f.hello(store.issue(cartPeerID: f.cartID, now: f.now), peerID: UUID())
    #expect(throws: PairingError.unauthorized) { try store.consume(hello, cartSalt: f.cartSalt, now: f.now) }
}

@Test func boundPeerProofAccepted() throws {
    let f = PairingFixture()
    var store = PairingInvitationStore(sessionID: f.sessionID, boundPeerID: f.peerID)
    let invitation = store.issue(cartPeerID: f.cartID, now: f.now)
    try store.consume(try f.hello(invitation), cartSalt: f.cartSalt, now: f.now)
    #expect(store.boundPeerID == f.peerID)
    #expect(store.credential == PairingCredential(peerID: f.peerID, secret: invitation.secret))
}

@Test func storedCredentialVerifiesHello() throws {
    let f = PairingFixture()
    var store = PairingInvitationStore(sessionID: f.sessionID)
    let invitation = store.issue(cartPeerID: f.cartID, now: f.now)
    try store.consume(try f.hello(invitation), cartSalt: f.cartSalt, now: f.now)
    let credential = try #require(store.credential)
    let hello = try f.hello(invitation, secret: credential.secret)
    #expect(PairingProof.verify(hello, secret: credential.secret, cartPeerID: f.cartID, cartSalt: f.cartSalt))
    #expect(!PairingProof.verify(hello, secret: Data(repeating: 3, count: 32), cartPeerID: f.cartID, cartSalt: f.cartSalt))
}
