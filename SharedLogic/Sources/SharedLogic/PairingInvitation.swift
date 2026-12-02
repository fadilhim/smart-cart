import CryptoKit
import Foundation

/// The one-time QR payload. Treat the secret as a password and never log it.
public struct PairingInvitation: Codable, Equatable, Sendable {
    public let invitationID: UUID
    public let cartPeerID: UUID
    public let secret: Data
    public let issuedAt: Date
    public let expiresAt: Date
}

/// A long-lived pairing secret for one phone, kept after the invitation is spent so reconnects need no new QR.
public struct PairingCredential: Codable, Equatable, Sendable {
    public let peerID: UUID
    public let secret: Data

    public init(peerID: UUID, secret: Data) {
        self.peerID = peerID
        self.secret = secret
    }
}

/// Failure to authenticate or consume a pairing invitation.
public enum PairingError: Error, Equatable, Sendable {
    case missingInvitation, expired, reused, revoked, unauthorized, invalidChallenge
}

/// Owns one invitation and rejects reuse; persist the bound peer separately before granting a session.
public struct PairingInvitationStore {
    private enum Status { case issued, consumed, revoked }
    private var invitation: PairingInvitation?
    private var status: Status = .revoked
    public private(set) var boundPeerID: UUID?
    private let sessionID: UUID

    public init(sessionID: UUID, boundPeerID: UUID? = nil) {
        self.sessionID = sessionID
        self.boundPeerID = boundPeerID
    }

    public mutating func issue(cartPeerID: UUID, now: Date = Date()) -> PairingInvitation {
        let key = SymmetricKey(size: .bits256)
        let secret = key.withUnsafeBytes { Data($0) }
        let value = PairingInvitation(invitationID: UUID(), cartPeerID: cartPeerID, secret: secret, issuedAt: now, expiresAt: now.addingTimeInterval(90))
        invitation = value
        status = .issued
        return value
    }

    public mutating func revoke() { status = .revoked }

    /// The reusable credential for the bound peer, available once an invitation has been consumed.
    public var credential: PairingCredential? {
        guard status == .consumed, let invitation, let boundPeerID else { return nil }
        return PairingCredential(peerID: boundPeerID, secret: invitation.secret)
    }

    /// Checks a hello proof and binds the first phone. Call only after explicit cart confirmation.
    /// `cartSalt` is the salt the cart sent in its challenge for this connection.
    public mutating func consume(_ hello: CartHello, cartSalt: Data, now: Date = Date()) throws {
        guard let invitation else { throw PairingError.missingInvitation }
        switch status {
        case .revoked: throw PairingError.revoked
        case .consumed: throw PairingError.reused
        case .issued: break
        }
        guard now >= invitation.issuedAt && now < invitation.expiresAt else { throw PairingError.expired }
        guard hello.version == cartProtocolVersion, hello.role == .phone,
              hello.invitationID == invitation.invitationID, hello.sessionID == sessionID,
              hello.challenge.count == 32, hello.phoneSalt.count == 32,
              boundPeerID == nil || boundPeerID == hello.peerID else { throw PairingError.unauthorized }
        guard PairingProof.verify(hello, secret: invitation.secret, cartPeerID: invitation.cartPeerID, cartSalt: cartSalt) else {
            throw PairingError.unauthorized
        }
        boundPeerID = hello.peerID
        status = .consumed
    }
}

/// Builds and checks the two handshake proofs. Both bind the connection challenge and both salts,
/// so a proof cannot be replayed onto another connection.
public enum PairingProof {
    /// The invitation id a phone sends when it reconnects with a stored credential and no live invitation.
    public static let reconnectInvitationID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    static func helloInput(invitationID: UUID, cartPeerID: UUID, peerID: UUID, sessionID: UUID, version: Int, challenge: Data, cartSalt: Data, phoneSalt: Data) -> Data {
        var input = Data("smartcart-pairing-v2|\(version)|\(CartPeerRole.phone.rawValue)|\(invitationID.uuidString)|\(cartPeerID.uuidString)|\(peerID.uuidString)|\(sessionID.uuidString)|".utf8)
        input.append(challenge)
        input.append(cartSalt)
        input.append(phoneSalt)
        return input
    }

    static func ackInput(sessionID: UUID, revision: UInt64, challenge: Data, phoneSalt: Data, cartSalt: Data) -> Data {
        var input = Data("smartcart-ack-v2|\(sessionID.uuidString)|\(revision)|".utf8)
        input.append(challenge)
        input.append(phoneSalt)
        input.append(cartSalt)
        return input
    }

    /// Signs the phone's hello for the given connection salts.
    public static func make(secret: Data, peerID: UUID, invitationID: UUID, cartPeerID: UUID, sessionID: UUID, challenge: Data, cartSalt: Data, phoneSalt: Data) throws -> CartHello {
        guard secret.count == 32, challenge.count == 32, cartSalt.count == 32, phoneSalt.count == 32 else { throw PairingError.invalidChallenge }
        let input = helloInput(invitationID: invitationID, cartPeerID: cartPeerID, peerID: peerID, sessionID: sessionID, version: cartProtocolVersion, challenge: challenge, cartSalt: cartSalt, phoneSalt: phoneSalt)
        let proof = HMAC<SHA256>.authenticationCode(for: input, using: SymmetricKey(data: secret))
        return CartHello(role: .phone, peerID: peerID, invitationID: invitationID, sessionID: sessionID, challenge: challenge, phoneSalt: phoneSalt, pairingProof: Data(proof))
    }

    /// Checks a hello against a secret the cart already holds; works with an invitation or a stored credential.
    public static func verify(_ hello: CartHello, secret: Data, cartPeerID: UUID, cartSalt: Data) -> Bool {
        guard hello.role == .phone, hello.version == cartProtocolVersion, secret.count == 32 else { return false }
        let input = helloInput(invitationID: hello.invitationID, cartPeerID: cartPeerID, peerID: hello.peerID, sessionID: hello.sessionID, version: hello.version, challenge: hello.challenge, cartSalt: cartSalt, phoneSalt: hello.phoneSalt)
        return HMAC<SHA256>.isValidAuthenticationCode(hello.pairingProof, authenticating: input, using: SymmetricKey(data: secret))
    }

    /// Signs the cart's confirmation using the salts of the connection the phone asked on.
    /// The revision is inside the proof, so the phone cannot be told a revision the cart did not sign.
    public static func makeAck(secret: Data, sessionID: UUID, revision: UInt64, challenge: Data, phoneSalt: Data, cartSalt: Data) -> CartHelloAck {
        let proof = HMAC<SHA256>.authenticationCode(for: ackInput(sessionID: sessionID, revision: revision, challenge: challenge, phoneSalt: phoneSalt, cartSalt: cartSalt), using: SymmetricKey(data: secret))
        return CartHelloAck(sessionID: sessionID, revision: revision, cartProof: Data(proof))
    }

    /// True only when the cart proved it holds the same secret for this exact connection.
    public static func verifyAck(_ ack: CartHelloAck, secret: Data, sessionID: UUID, challenge: Data, phoneSalt: Data, cartSalt: Data) -> Bool {
        guard ack.sessionID == sessionID, secret.count == 32 else { return false }
        let input = ackInput(sessionID: sessionID, revision: ack.revision, challenge: challenge, phoneSalt: phoneSalt, cartSalt: cartSalt)
        return HMAC<SHA256>.isValidAuthenticationCode(ack.cartProof, authenticating: input, using: SymmetricKey(data: secret))
    }
}
