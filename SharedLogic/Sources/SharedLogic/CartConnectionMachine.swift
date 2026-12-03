import CryptoKit
import Foundation

/// A typed handshake failure. The connection is dead after any of these; open a new one.
public enum CartHandshakeError: Error, Equatable, Sendable {
    case unexpectedMessage, sessionMismatch, unauthorized, expired, invalidProof, alreadyEstablished, invalidChallenge
}

/// The three-message pairing handshake: cart sends a challenge, phone proves the secret, cart confirms.
///
/// Pure and synchronous. The caller owns the transport, the clock, and persistence. On the cart the
/// handshake stops at `awaitingCartConfirmation` until a human calls `confirmPairing`.
public struct CartConnectionMachine {
    public enum State: Equatable, Sendable {
        case idle
        /// Cart: challenge sent, waiting for a hello. Phone: hello sent, waiting for the ack.
        case awaitingHello
        case awaitingCartConfirmation(peerID: UUID)
        case established(peerID: UUID)
        case failed(CartHandshakeError)
    }

    public private(set) var state: State = .idle
    public let role: CartPeerRole
    /// This side's identity: the cart's own id, or the phone's id on the connection.
    public let peerID: UUID
    private let sessionID: UUID
    private let cartPeerID: UUID
    private let invitation: PairingInvitation?
    private let credential: PairingCredential?
    /// The cart's durable session revision, echoed in the ack so the phone knows what it is joining.
    ///
    /// The cart keeps this current: a connection outlives many cart changes, so the ack is built from the
    /// revision at the moment it is sent, not from whatever the revision was when the connection opened. The
    /// phone passes the revision it already has and never changes it.
    public var revision: UInt64
    private var challenge: CartChallenge?
    private var pendingHello: CartHello?
    /// Blocks a second hello on this connection. It is not the single-use guarantee: that lives in
    /// `PairingInvitationStore.consume`, which the cart calls before acking. A new connection with the
    /// same invitation reaches confirmation again here, and only the store refuses it.
    private var invitationSpent = false
    private var revoked = false

    /// `peerID` identifies the phone; on the phone it defaults to the stored credential's peer, else a fresh id.
    /// `revision` is the cart's stored session revision; the phone passes the revision it already has.
    public init(role: CartPeerRole, sessionID: UUID, cartPeerID: UUID, invitation: PairingInvitation?, credential: PairingCredential?, peerID: UUID? = nil, revision: UInt64 = 0) {
        self.role = role
        self.sessionID = sessionID
        self.cartPeerID = cartPeerID
        self.invitation = invitation
        self.credential = credential
        self.revision = revision
        self.peerID = peerID ?? (role == .phone ? credential?.peerID ?? UUID() : cartPeerID)
    }

    /// What this side must send next. The cart opens with a challenge; the phone's hello comes back
    /// from `handle`, which is where it learns the challenge.
    public mutating func send() -> [CartProtocolMessage] {
        guard role == .cart, state == .idle else { return [] }
        let challenge = CartChallenge(cartPeerID: cartPeerID, sessionID: sessionID, challenge: Self.randomBytes(), cartSalt: Self.randomBytes())
        self.challenge = challenge
        state = .awaitingHello
        return [.challenge(challenge)]
    }

    /// Applies one inbound message and returns what to send in response.
    public mutating func handle(_ message: CartProtocolMessage, now: Date = Date()) throws -> [CartProtocolMessage] {
        if case .failed(let error) = state { throw error }
        switch message {
        case .challenge(let value): return try accept(value)
        case .hello(let value): return try accept(value, now: now)
        case .helloAck(let value): return try accept(value)
        case .error(let remote): throw fail(remote.code == .expired ? .expired : .unauthorized)
        // Commands and results belong to the sealed channel, never to the handshake.
        case .snapshot, .command, .commandResult, .ping: throw fail(.unexpectedMessage)
        }
    }

    /// Cart only: accept the pending phone and emit the ack that proves the cart holds the secret.
    public mutating func confirmPairing() -> [CartProtocolMessage] {
        guard role == .cart, case .awaitingCartConfirmation(let peerID) = state, let challenge, let pendingHello else { return [] }
        guard let secret = signingSecret(for: peerID) else { return [] }
        let ack = PairingProof.makeAck(secret: secret, sessionID: sessionID, revision: revision, challenge: challenge.challenge, phoneSalt: pendingHello.phoneSalt, cartSalt: challenge.cartSalt)
        invitationSpent = true
        state = .established(peerID: peerID)
        return [.helloAck(ack)]
    }

    /// Cart only: refuse the pending phone and fail closed.
    public mutating func rejectPairing() -> [CartProtocolMessage] {
        guard role == .cart, case .awaitingCartConfirmation = state else { return [] }
        pendingHello = nil
        state = .failed(.unauthorized)
        return [.error(CartRemoteError(code: .unauthorized, message: "pairing rejected"))]
    }

    /// Cart only: revoke the invitation so later hellos cannot use it. An in-flight confirmation is
    /// cancelled too, so a revoked cart can never be paired by a phone already at the prompt.
    public mutating func revoke() {
        revoked = true
        if case .awaitingCartConfirmation = state { state = .failed(.unauthorized) }
    }

    // MARK: - Messages

    private mutating func accept(_ value: CartChallenge) throws -> [CartProtocolMessage] {
        guard role == .phone, state == .idle else { throw fail(.unexpectedMessage) }
        guard value.version == cartProtocolVersion, value.sessionID == sessionID else { throw fail(.sessionMismatch) }
        guard value.cartPeerID == cartPeerID, value.challenge.count == 32, value.cartSalt.count == 32 else { throw fail(.invalidChallenge) }
        guard let (secret, invitationID) = phoneSigning else { throw fail(.unauthorized) }
        let salt = Self.randomBytes()
        let hello = try PairingProof.make(secret: secret, peerID: peerID, invitationID: invitationID, cartPeerID: cartPeerID, sessionID: sessionID, challenge: value.challenge, cartSalt: value.cartSalt, phoneSalt: salt)
        challenge = value
        pendingHello = hello
        state = .awaitingHello
        return [.hello(hello)]
    }

    private mutating func accept(_ hello: CartHello, now: Date) throws -> [CartProtocolMessage] {
        guard role == .cart else { throw fail(.unexpectedMessage) }
        if invitationSpent { throw fail(.unauthorized) }
        switch state {
        case .awaitingHello: break
        case .established(let boundPeerID): throw fail(hello.peerID == boundPeerID ? .alreadyEstablished : .unauthorized)
        default: throw fail(.unexpectedMessage)
        }
        guard let challenge else { throw fail(.unexpectedMessage) }
        guard hello.version == cartProtocolVersion, hello.sessionID == sessionID else { throw fail(.sessionMismatch) }
        guard hello.role == .phone, hello.challenge == challenge.challenge else { throw fail(.invalidProof) }

        // A stored credential is the cart's binding: it skips confirmation, and no other peer may pair.
        if let credential {
            guard credential.peerID == hello.peerID else { throw fail(.unauthorized) }
            guard PairingProof.verify(hello, secret: credential.secret, cartPeerID: cartPeerID, cartSalt: challenge.cartSalt) else { throw fail(.invalidProof) }
            pendingHello = hello
            state = .established(peerID: hello.peerID)
            return [.helloAck(PairingProof.makeAck(secret: credential.secret, sessionID: sessionID, revision: revision, challenge: challenge.challenge, phoneSalt: hello.phoneSalt, cartSalt: challenge.cartSalt))]
        }

        guard let invitation, !revoked, invitation.cartPeerID == cartPeerID, invitation.invitationID == hello.invitationID else { throw fail(.unauthorized) }
        guard now >= invitation.issuedAt, now < invitation.expiresAt else { throw fail(.expired) }
        guard PairingProof.verify(hello, secret: invitation.secret, cartPeerID: cartPeerID, cartSalt: challenge.cartSalt) else { throw fail(.invalidProof) }
        pendingHello = hello
        state = .awaitingCartConfirmation(peerID: hello.peerID)
        return []
    }

    private mutating func accept(_ ack: CartHelloAck) throws -> [CartProtocolMessage] {
        guard role == .phone, state == .awaitingHello, let challenge, let pendingHello else { throw fail(.unexpectedMessage) }
        guard ack.sessionID == sessionID else { throw fail(.sessionMismatch) }
        guard let (secret, _) = phoneSigning else { throw fail(.unauthorized) }
        guard PairingProof.verifyAck(ack, secret: secret, sessionID: sessionID, challenge: challenge.challenge, phoneSalt: pendingHello.phoneSalt, cartSalt: challenge.cartSalt) else {
            throw fail(.invalidProof)
        }
        state = .established(peerID: cartPeerID)
        return []
    }

    // MARK: - Helpers

    /// The phone signs with the stored credential when it has one, else with the invitation.
    private var phoneSigning: (secret: Data, invitationID: UUID)? {
        if let credential { return (credential.secret, PairingProof.reconnectInvitationID) }
        if let invitation { return (invitation.secret, invitation.invitationID) }
        return nil
    }

    /// The cart's secret for the phone it is about to confirm: the credential's, else the invitation's.
    private func signingSecret(for peer: UUID) -> Data? {
        if let credential, credential.peerID == peer { return credential.secret }
        guard !revoked, let invitation, invitation.cartPeerID == cartPeerID else { return nil }
        return invitation.secret
    }

    private mutating func fail(_ error: CartHandshakeError) -> CartHandshakeError {
        state = .failed(error)
        return error
    }

    private static func randomBytes() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }
}
