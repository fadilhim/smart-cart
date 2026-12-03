import Foundation
import Testing
@testable import SharedLogic

private struct Handshake {
    let sessionID = UUID()
    let cartID = UUID()
    let phoneID = UUID()
    let now = Date(timeIntervalSince1970: 1_000)

    func invitation(_ store: inout PairingInvitationStore) -> PairingInvitation {
        store.issue(cartPeerID: cartID, now: now)
    }

    func cart(invitation: PairingInvitation?, credential: PairingCredential? = nil) -> CartConnectionMachine {
        CartConnectionMachine(role: .cart, sessionID: sessionID, cartPeerID: cartID, invitation: invitation, credential: credential)
    }

    func phone(invitation: PairingInvitation?, credential: PairingCredential? = nil) -> CartConnectionMachine {
        CartConnectionMachine(role: .phone, sessionID: sessionID, cartPeerID: cartID, invitation: invitation, credential: credential, peerID: phoneID)
    }

    func hello(secret: Data, peerID: UUID? = nil, sessionID: UUID? = nil) throws -> CartHello {
        try PairingProof.make(secret: secret, peerID: peerID ?? phoneID, invitationID: UUID(), cartPeerID: cartID, sessionID: sessionID ?? self.sessionID, challenge: Data(repeating: 1, count: 32), cartSalt: Data(repeating: 2, count: 32), phoneSalt: Data(repeating: 3, count: 32))
    }

    /// Runs challenge and hello, leaving the cart waiting for a human decision.
    func pairUp() throws -> (cart: CartConnectionMachine, phone: CartConnectionMachine) {
        var store = PairingInvitationStore(sessionID: sessionID)
        let invitation = self.invitation(&store)
        var cart = self.cart(invitation: invitation)
        var phone = self.phone(invitation: invitation)
        let challenge = try #require(cart.send().first)
        let hello = try #require(try phone.handle(challenge, now: now).first)
        #expect(try cart.handle(hello, now: now).isEmpty)
        return (cart, phone)
    }
}

@Test func cartHappyPathRequiresConfirmation() throws {
    let h = Handshake()
    var cart = try h.pairUp().cart
    #expect(cart.state == .awaitingCartConfirmation(peerID: h.phoneID))
    let ack = cart.confirmPairing()
    #expect(ack.count == 1)
    #expect(cart.state == .established(peerID: h.phoneID))
}

@Test func phoneHappyPathEstablishesOnValidAck() throws {
    let h = Handshake()
    var paired = try h.pairUp()
    #expect(paired.phone.state == .awaitingHello)
    let ack = try #require(paired.cart.confirmPairing().first)
    #expect(try paired.phone.handle(ack, now: h.now).isEmpty)
    #expect(paired.phone.state == .established(peerID: h.cartID))
}

@Test func reconnectWithCredentialSkipsConfirmation() throws {
    let h = Handshake()
    var store = PairingInvitationStore(sessionID: h.sessionID)
    let invitation = h.invitation(&store)
    var firstCart = h.cart(invitation: invitation)
    var firstPhone = h.phone(invitation: invitation)
    let challenge = try #require(firstCart.send().first)
    _ = try firstCart.handle(try #require(try firstPhone.handle(challenge, now: h.now).first), now: h.now)
    let ack = try #require(firstCart.confirmPairing().first)
    _ = try firstPhone.handle(ack, now: h.now)
    let credential = PairingCredential(peerID: h.phoneID, secret: invitation.secret)

    var cart = h.cart(invitation: nil, credential: credential)
    var phone = h.phone(invitation: nil, credential: credential)
    let reconnectChallenge = try #require(cart.send().first)
    let hello = try #require(try phone.handle(reconnectChallenge, now: h.now).first)
    let reconnectAck = try #require(try cart.handle(hello, now: h.now).first)

    #expect(cart.state == .established(peerID: h.phoneID))
    #expect(try phone.handle(reconnectAck, now: h.now).isEmpty)
    #expect(phone.state == .established(peerID: h.cartID))
}

@Test func phoneRejectsChallengeForAnotherSession() throws {
    let h = Handshake()
    var phone = h.phone(invitation: nil)
    let challenge = CartChallenge(cartPeerID: h.cartID, sessionID: UUID(), challenge: Data(repeating: 1, count: 32), cartSalt: Data(repeating: 2, count: 32))
    #expect(throws: CartHandshakeError.sessionMismatch) { try phone.handle(.challenge(challenge)) }
    #expect(phone.state == .failed(.sessionMismatch))
}

@Test func phoneRejectsChallengeForAnotherCart() throws {
    let h = Handshake()
    var phone = h.phone(invitation: nil)
    let challenge = CartChallenge(cartPeerID: UUID(), sessionID: h.sessionID, challenge: Data(repeating: 1, count: 32), cartSalt: Data(repeating: 2, count: 32))
    #expect(throws: CartHandshakeError.invalidChallenge) { try phone.handle(.challenge(challenge)) }
    #expect(phone.state == .failed(.invalidChallenge))
}

@Test func phoneRejectsBadCartProof() throws {
    let h = Handshake()
    var paired = try h.pairUp()
    _ = paired.cart.confirmPairing()
    let forged = CartHelloAck(sessionID: h.sessionID, revision: 0, cartProof: Data(repeating: 0, count: 32))
    #expect(throws: CartHandshakeError.invalidProof) { try paired.phone.handle(.helloAck(forged)) }
    #expect(paired.phone.state == .failed(.invalidProof))
}

@Test func cartRejectsHelloBeforeChallenge() throws {
    let h = Handshake()
    var store = PairingInvitationStore(sessionID: h.sessionID)
    let invitation = h.invitation(&store)
    var cart = h.cart(invitation: invitation)
    #expect(throws: CartHandshakeError.unexpectedMessage) { try cart.handle(.hello(h.hello(secret: invitation.secret)), now: h.now) }
    #expect(cart.state == .failed(.unexpectedMessage))
}

@Test func cartRejectsHelloWithWrongSession() throws {
    let h = Handshake()
    var store = PairingInvitationStore(sessionID: h.sessionID)
    let invitation = h.invitation(&store)
    var cart = h.cart(invitation: invitation)
    _ = cart.send()
    let hello = try h.hello(secret: invitation.secret, sessionID: UUID())
    #expect(throws: CartHandshakeError.sessionMismatch) { try cart.handle(.hello(hello), now: h.now) }
    #expect(cart.state == .failed(.sessionMismatch))
}

@Test func cartRejectsExpiredInvitation() throws {
    let h = Handshake()
    var store = PairingInvitationStore(sessionID: h.sessionID)
    let invitation = h.invitation(&store)
    var cart = h.cart(invitation: invitation)
    var phone = h.phone(invitation: invitation)
    let challenge = try #require(cart.send().first)
    let hello = try #require(try phone.handle(challenge, now: h.now).first)
    #expect(throws: CartHandshakeError.expired) { try cart.handle(hello, now: h.now.addingTimeInterval(90)) }
    #expect(cart.state == .failed(.expired))
}

@Test func cartRejectsRevokedInvitation() throws {
    let h = Handshake()
    var store = PairingInvitationStore(sessionID: h.sessionID)
    let invitation = h.invitation(&store)
    var cart = h.cart(invitation: invitation)
    var phone = h.phone(invitation: invitation)
    let challenge = try #require(cart.send().first)
    let hello = try #require(try phone.handle(challenge, now: h.now).first)
    cart.revoke()
    #expect(throws: CartHandshakeError.unauthorized) { try cart.handle(hello, now: h.now) }
    #expect(cart.state == .failed(.unauthorized))
}

@Test func cartRejectsWrongSecret() throws {
    let h = Handshake()
    var store = PairingInvitationStore(sessionID: h.sessionID)
    let invitation = h.invitation(&store)
    var cart = h.cart(invitation: invitation)
    var phone = h.phone(invitation: PairingInvitation(invitationID: invitation.invitationID, cartPeerID: invitation.cartPeerID, secret: Data(repeating: 0, count: 32), issuedAt: invitation.issuedAt, expiresAt: invitation.expiresAt))
    let challenge = try #require(cart.send().first)
    let hello = try #require(try phone.handle(challenge, now: h.now).first)
    #expect(throws: CartHandshakeError.invalidProof) { try cart.handle(hello, now: h.now) }
    #expect(cart.state == .failed(.invalidProof))
}

@Test func cartRejectsReusedInvitation() throws {
    let h = Handshake()
    var paired = try h.pairUp()
    _ = paired.cart.confirmPairing()
    let replay = CartHello(role: .phone, peerID: h.phoneID, invitationID: UUID(), sessionID: h.sessionID, challenge: Data(repeating: 1, count: 32), phoneSalt: Data(repeating: 2, count: 32), pairingProof: Data(repeating: 3, count: 32))
    #expect(throws: CartHandshakeError.unauthorized) { try paired.cart.handle(.hello(replay), now: h.now) }
    #expect(paired.cart.state == .failed(.unauthorized))
}

@Test func cartRejectsSecondPeerWhileBound() throws {
    let h = Handshake()
    let credential = PairingCredential(peerID: h.phoneID, secret: Data(repeating: 5, count: 32))
    var cart = h.cart(invitation: nil, credential: credential)
    guard case .challenge(let challenge) = try #require(cart.send().first) else { Issue.record("expected a challenge"); return }
    let stranger = try PairingProof.make(secret: credential.secret, peerID: UUID(), invitationID: PairingProof.reconnectInvitationID, cartPeerID: h.cartID, sessionID: h.sessionID, challenge: challenge.challenge, cartSalt: challenge.cartSalt, phoneSalt: Data(repeating: 6, count: 32))
    #expect(throws: CartHandshakeError.unauthorized) { try cart.handle(.hello(stranger), now: h.now) }
    #expect(cart.state == .failed(.unauthorized))
}

@Test func confirmAndRejectOnlyActWhileAwaitingConfirmation() throws {
    let h = Handshake()
    var store = PairingInvitationStore(sessionID: h.sessionID)
    var idleCart = h.cart(invitation: h.invitation(&store))
    #expect(idleCart.confirmPairing().isEmpty)
    #expect(idleCart.rejectPairing().isEmpty)
    #expect(idleCart.state == .idle)

    var establishedCart = try h.pairUp().cart
    _ = establishedCart.confirmPairing()
    #expect(establishedCart.confirmPairing().isEmpty)
    #expect(establishedCart.rejectPairing().isEmpty)
    #expect(establishedCart.state == .established(peerID: h.phoneID))
}

@Test func rejectPairingFailsClosed() throws {
    let h = Handshake()
    var paired = try h.pairUp()
    let rejection = try #require(paired.cart.rejectPairing().first)
    #expect(rejection == .error(CartRemoteError(code: .unauthorized, message: "pairing rejected")))
    #expect(paired.cart.state == .failed(.unauthorized))
    #expect(throws: CartHandshakeError.unauthorized) { try paired.cart.handle(.ping) }
}

@Test func ackCarriesSessionRevision() throws {
    let h = Handshake()
    var store = PairingInvitationStore(sessionID: h.sessionID)
    let invitation = h.invitation(&store)
    var cart = CartConnectionMachine(role: .cart, sessionID: h.sessionID, cartPeerID: h.cartID, invitation: invitation, credential: nil, revision: 7)
    var phone = h.phone(invitation: invitation)
    let challenge = try #require(cart.send().first)
    let hello = try #require(try phone.handle(challenge, now: h.now).first)
    _ = try cart.handle(hello, now: h.now)
    guard case .helloAck(let ack) = try #require(cart.confirmPairing().first) else { Issue.record("expected an ack"); return }
    #expect(ack.revision == 7)
}

@Test func credentialAckCarriesSessionRevision() throws {
    let h = Handshake()
    let credential = PairingCredential(peerID: h.phoneID, secret: Data(repeating: 5, count: 32))
    var cart = CartConnectionMachine(role: .cart, sessionID: h.sessionID, cartPeerID: h.cartID, invitation: nil, credential: credential, revision: 3)
    var phone = h.phone(invitation: nil, credential: credential)
    let challenge = try #require(cart.send().first)
    let hello = try #require(try phone.handle(challenge, now: h.now).first)
    guard case .helloAck(let ack) = try #require(try cart.handle(hello, now: h.now).first) else { Issue.record("expected an ack"); return }
    #expect(ack.revision == 3)
}

@Test func revokeCancelsInFlightConfirmation() throws {
    let h = Handshake()
    var paired = try h.pairUp()
    paired.cart.revoke()
    #expect(paired.cart.state == .failed(.unauthorized))
    #expect(paired.cart.confirmPairing().isEmpty)
}

@Test func ackRevisionIsSigned() throws {
    let secret = Data(repeating: 4, count: 32)
    let sessionID = UUID()
    let challenge = Data(repeating: 1, count: 32)
    let phoneSalt = Data(repeating: 2, count: 32)
    let cartSalt = Data(repeating: 3, count: 32)
    let ack = PairingProof.makeAck(secret: secret, sessionID: sessionID, revision: 5, challenge: challenge, phoneSalt: phoneSalt, cartSalt: cartSalt)
    #expect(PairingProof.verifyAck(ack, secret: secret, sessionID: sessionID, challenge: challenge, phoneSalt: phoneSalt, cartSalt: cartSalt))

    // Rewriting only the revision must break the proof a LAN attacker could otherwise tamper with.
    let tampered = CartHelloAck(sessionID: sessionID, revision: 6, cartProof: ack.cartProof)
    #expect(!PairingProof.verifyAck(tampered, secret: secret, sessionID: sessionID, challenge: challenge, phoneSalt: phoneSalt, cartSalt: cartSalt))
}
