import Foundation

/// The supported version of the cart handshake protocol.
public let cartProtocolVersion = 1

/// A peer's role in the cart connection.
public enum CartPeerRole: String, Codable, Sendable {
    case cart, phone
}

/// A handshake carrying an invitation proof, never the invitation secret itself.
public struct CartHello: Codable, Equatable, Sendable {
    public let version: Int
    public let role: CartPeerRole
    public let peerID: UUID
    public let invitationID: UUID
    public let sessionID: UUID
    public let challenge: Data
    public let pairingProof: Data

    public init(version: Int = cartProtocolVersion, role: CartPeerRole, peerID: UUID, invitationID: UUID, sessionID: UUID, challenge: Data, pairingProof: Data) {
        self.version = version
        self.role = role
        self.peerID = peerID
        self.invitationID = invitationID
        self.sessionID = sessionID
        self.challenge = challenge
        self.pairingProof = pairingProof
    }

    public func validateVersion() throws {
        guard version == cartProtocolVersion else { throw CartProtocolError.unsupportedVersion(version) }
    }
}

/// A product identifier and quantity in a cart snapshot.
public struct CartLine: Codable, Equatable, Sendable {
    public let productID: String
    public let quantity: Int

    public init(productID: String, quantity: Int) {
        self.productID = productID
        self.quantity = quantity
    }
}

/// The initial empty cart state for a durable session.
public struct CartSnapshot: Codable, Equatable, Sendable {
    public let sessionID: UUID
    public let revision: UInt64
    public let cart: [CartLine]

    public init(sessionID: UUID, revision: UInt64) {
        self.sessionID = sessionID
        self.revision = revision
        self.cart = []
    }
}

/// An error reported by the remote peer.
public struct CartRemoteError: Codable, Equatable, Sendable {
    public enum Code: String, Codable, Sendable {
        case unsupportedVersion, malformed, unauthorized, expired, rejected, internalError
    }
    public let code: Code
    public let message: String

    public init(code: Code, message: String) {
        self.code = code
        self.message = message
    }
}

/// A typed message on the cart connection.
public enum CartProtocolMessage: Codable, Equatable, Sendable {
    case hello(CartHello)
    case helloAck
    case snapshot(CartSnapshot)
    case error(CartRemoteError)
    case ping

    private enum CodingKeys: String, CodingKey { case kind, payload }
    private enum Kind: String, Codable { case hello, helloAck, snapshot, error, ping }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawKind = try container.decode(String.self, forKey: .kind)
        guard let kind = Kind(rawValue: rawKind) else { throw CartProtocolError.unsupportedMessage(rawKind) }
        switch kind {
        case .hello:
            let hello = try container.decode(CartHello.self, forKey: .payload)
            try hello.validateVersion()
            self = .hello(hello)
        case .helloAck: self = .helloAck
        case .snapshot: self = .snapshot(try container.decode(CartSnapshot.self, forKey: .payload))
        case .error: self = .error(try container.decode(CartRemoteError.self, forKey: .payload))
        case .ping: self = .ping
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .hello(let value):
            try container.encode(Kind.hello, forKey: .kind)
            try container.encode(value, forKey: .payload)
        case .helloAck: try container.encode(Kind.helloAck, forKey: .kind)
        case .snapshot(let value):
            try container.encode(Kind.snapshot, forKey: .kind)
            try container.encode(value, forKey: .payload)
        case .error(let value):
            try container.encode(Kind.error, forKey: .kind)
            try container.encode(value, forKey: .payload)
        case .ping: try container.encode(Kind.ping, forKey: .kind)
        }
    }
}

/// Errors parsing frames and negotiating the cart protocol.
public enum CartProtocolError: Error, Equatable, Sendable {
    case frameTooLarge
    case malformedMessage
    case unsupportedMessage(String)
    case unsupportedVersion(Int)
}
