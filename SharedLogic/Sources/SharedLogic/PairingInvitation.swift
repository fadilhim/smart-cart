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

    /// Checks a hello proof and binds the first phone. Call only after explicit cart confirmation.
    public mutating func consume(_ hello: CartHello, now: Date = Date()) throws {
        guard let invitation else { throw PairingError.missingInvitation }
        switch status {
        case .revoked: throw PairingError.revoked
        case .consumed: throw PairingError.reused
        case .issued: break
        }
        guard now >= invitation.issuedAt && now < invitation.expiresAt else { throw PairingError.expired }
        guard hello.challenge.count == 32 else { throw PairingError.invalidChallenge }
        guard hello.version == cartProtocolVersion, hello.role == .phone,
              hello.invitationID == invitation.invitationID, hello.sessionID == sessionID,
              boundPeerID == nil || boundPeerID == hello.peerID else { throw PairingError.unauthorized }
        let expectedInput = PairingProof.input(invitation: invitation, hello: hello)
        guard HMAC<SHA256>.isValidAuthenticationCode(hello.pairingProof, authenticating: expectedInput, using: SymmetricKey(data: invitation.secret)) else {
            throw PairingError.unauthorized
        }
        boundPeerID = hello.peerID
        status = .consumed
    }
}

/// Computes a proof binding the invitation, cart, phone, session and fresh challenge.
public enum PairingProof {
    public static func make(invitation: PairingInvitation, peerID: UUID, sessionID: UUID, challenge: Data) throws -> CartHello {
        guard invitation.secret.count == 32, challenge.count == 32 else { throw PairingError.invalidChallenge }
        let unsigned = CartHello(role: .phone, peerID: peerID, invitationID: invitation.invitationID, sessionID: sessionID, challenge: challenge, pairingProof: Data())
        let proof = HMAC<SHA256>.authenticationCode(for: input(invitation: invitation, hello: unsigned), using: SymmetricKey(data: invitation.secret))
        return CartHello(role: .phone, peerID: peerID, invitationID: invitation.invitationID, sessionID: sessionID, challenge: challenge, pairingProof: Data(proof))
    }

    static func input(invitation: PairingInvitation, hello: CartHello) -> Data {
        var input = Data("smartcart-pairing-v1|\(hello.version)|\(hello.role.rawValue)|\(invitation.invitationID.uuidString)|\(invitation.cartPeerID.uuidString)|\(hello.peerID.uuidString)|\(hello.sessionID.uuidString)|".utf8)
        input.append(hello.challenge)
        return input
    }
}
