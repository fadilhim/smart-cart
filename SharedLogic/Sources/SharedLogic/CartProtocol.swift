import Foundation

/// The supported version of the cart handshake protocol.
///
/// Version 2 adds `CartSnapshot.pricing`. A version 1 peer would ignore that field and total the cart itself, so
/// the two sides could disagree about what the shopper owes; the version is matched exactly instead.
///
/// Encoding is not byte-stable: `JSONEncoder` escapes `/` and does not promise key order, so the same
/// logical message can produce different bytes. Compare decoded values, never encoded bytes.
public let cartProtocolVersion = 2

/// A peer's role in the cart connection.
public enum CartPeerRole: String, Codable, Sendable {
    case cart, phone
}

/// The cart's opening message. The cart speaks first so the phone can bind a challenge it did not choose.
public struct CartChallenge: Codable, Equatable, Sendable {
    public let version: Int
    public let cartPeerID: UUID
    public let sessionID: UUID
    public let challenge: Data
    public let cartSalt: Data

    public init(version: Int = cartProtocolVersion, cartPeerID: UUID, sessionID: UUID, challenge: Data, cartSalt: Data) {
        self.version = version
        self.cartPeerID = cartPeerID
        self.sessionID = sessionID
        self.challenge = challenge
        self.cartSalt = cartSalt
    }

    public func validateVersion() throws {
        guard version == cartProtocolVersion else { throw CartProtocolError.unsupportedVersion(version) }
    }
}

/// The phone's answer: it echoes the challenge and proves knowledge of the invitation secret.
/// Salts and the challenge are not validated here; the proof covers them.
public struct CartHello: Codable, Equatable, Sendable {
    public let version: Int
    public let role: CartPeerRole
    public let peerID: UUID
    public let invitationID: UUID
    public let sessionID: UUID
    public let challenge: Data
    public let phoneSalt: Data
    public let pairingProof: Data

    public init(version: Int = cartProtocolVersion, role: CartPeerRole, peerID: UUID, invitationID: UUID, sessionID: UUID, challenge: Data, phoneSalt: Data, pairingProof: Data) {
        self.version = version
        self.role = role
        self.peerID = peerID
        self.invitationID = invitationID
        self.sessionID = sessionID
        self.challenge = challenge
        self.phoneSalt = phoneSalt
        self.pairingProof = pairingProof
    }

    public func validateVersion() throws {
        guard version == cartProtocolVersion else { throw CartProtocolError.unsupportedVersion(version) }
    }
}

/// The cart's confirmation. `cartProof` proves the cart holds the same secret before the phone trusts it.
public struct CartHelloAck: Codable, Equatable, Sendable {
    public let sessionID: UUID
    public let revision: UInt64
    public let cartProof: Data

    public init(sessionID: UUID, revision: UInt64, cartProof: Data) {
        self.sessionID = sessionID
        self.revision = revision
        self.cartProof = cartProof
    }
}

/// A product identifier and quantity as it appears in a cart snapshot. The domain's `CartLine` is the
/// authority on cart contents; this is only the wire shape the snapshot carries.
public struct CartSnapshotLine: Codable, Equatable, Sendable {
    public let productID: String
    public let quantity: Int

    public init(productID: String, quantity: Int) {
        self.productID = productID
        self.quantity = quantity
    }
}

/// The cart state the cart publishes to the phone for a durable session. `cart` is empty only for a cart
/// that holds nothing; the cart's stored lines are the authority.
public struct CartSnapshot: Codable, Equatable, Sendable {
    public let sessionID: UUID
    public let revision: UInt64
    public let cart: [CartSnapshotLine]
    /// What the cart costs, priced once by the cart from its catalog and its promotions. Nil when the cart
    /// could not be priced, or when the sender has no pricing to offer: `cart` and `revision` are still
    /// authoritative, so the reader shows the cart and says the total is unavailable instead of totalling it
    /// itself.
    public let pricing: CartPricing?

    public init(sessionID: UUID, revision: UInt64, cart: [CartSnapshotLine] = [], pricing: CartPricing? = nil) {
        self.sessionID = sessionID
        self.revision = revision
        self.cart = cart
        self.pricing = pricing
    }
}

/// The wire form of `CartCommandRejection`. A stale command's current revision is not repeated here: the snapshot
/// in the same `CartCommandResultMessage` is the cart's revision, which is what a retry has to expect.
public enum CartCommandRejectionReason: String, Codable, Equatable, Sendable, CaseIterable {
    case unknownProduct
    case quantityOutOfRange
    case quantityExceedsLimit
    case wouldGoNegative
    case staleRevision
    case duplicateIDWithDifferentContent
    case cartFull
    case arithmeticOverflow

    /// Names the reason a domain rejection gave. `staleRevision`'s current revision travels in the snapshot instead.
    public init(_ rejection: CartCommandRejection) {
        switch rejection {
        case .unknownProduct: self = .unknownProduct
        case .quantityOutOfRange: self = .quantityOutOfRange
        case .quantityExceedsLimit: self = .quantityExceedsLimit
        case .wouldGoNegative: self = .wouldGoNegative
        case .staleRevision: self = .staleRevision
        case .duplicateIDWithDifferentContent: self = .duplicateIDWithDifferentContent
        case .cartFull: self = .cartFull
        case .arithmeticOverflow: self = .arithmeticOverflow
        }
    }
}

/// The cart's answer to one phone command. This is the wire form of `CartCommandResult`: the domain result keeps the
/// cart and the receipt, while the phone needs the outcome, the reason it was refused and a cart to resync from.
public struct CartCommandResultMessage: Codable, Equatable, Sendable {
    /// What became of the command. `applied` and `duplicate` both mean the cart holds the change exactly once, so
    /// the phone treats them the same way; `rejected` is the cart's refusal, answered with the reason.
    public enum Outcome: Codable, Equatable, Sendable {
        case applied
        case duplicate
        case rejected(CartCommandRejectionReason)
        /// The cart could not read or write its own cart, so it cannot say what became of the command. The phone
        /// shows this and keeps the command id: a retry is answered by the cart's journal like any other.
        case unavailable

        private enum CodingKeys: String, CodingKey { case kind, reason }
        private enum Kind: String, Codable { case applied, duplicate, rejected, unavailable }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            switch try container.decode(Kind.self, forKey: .kind) {
            case .applied: self = .applied
            case .duplicate: self = .duplicate
            case .unavailable: self = .unavailable
            case .rejected: self = .rejected(try container.decode(CartCommandRejectionReason.self, forKey: .reason))
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .applied: try container.encode(Kind.applied, forKey: .kind)
            case .duplicate: try container.encode(Kind.duplicate, forKey: .kind)
            case .unavailable: try container.encode(Kind.unavailable, forKey: .kind)
            case .rejected(let reason):
                try container.encode(Kind.rejected, forKey: .kind)
                try container.encode(reason, forKey: .reason)
            }
        }
    }

    public let commandID: UUID
    public let outcome: Outcome
    /// The cart as the cart vouches for it after the attempt, which is what the phone resyncs from. Nil only with
    /// `.unavailable`, where the cart cannot vouch for anything: the phone then keeps the cart it was showing
    /// rather than one the cart does not have.
    public let snapshot: CartSnapshot?

    public init(commandID: UUID, outcome: Outcome, snapshot: CartSnapshot?) {
        self.commandID = commandID
        self.outcome = outcome
        self.snapshot = snapshot
    }
}

extension CartCommandResultMessage {
    /// Builds the answer for a domain result. `.applied` and `.duplicate` both answer success with the authoritative
    /// snapshot, so a retrying caller treats them the same way; a rejection answers its reason with that same
    /// snapshot, so the phone can resync from a cart it evidently had the wrong picture of.
    public init(commandID: UUID, result: CartCommandResult, snapshot: CartSnapshot) {
        switch result {
        case .applied:
            self.init(commandID: commandID, outcome: .applied, snapshot: snapshot)
        case .duplicate:
            self.init(commandID: commandID, outcome: .duplicate, snapshot: snapshot)
        case .rejected(let rejection, _):
            self.init(commandID: commandID, outcome: .rejected(CartCommandRejectionReason(rejection)), snapshot: snapshot)
        }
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
    case challenge(CartChallenge)
    case hello(CartHello)
    case helloAck(CartHelloAck)
    case snapshot(CartSnapshot)
    /// A phone's request to change the cart. It carries the sender's `expectedRevision` and never cart state: the
    /// cart is the only writer, so a phone asks for changes and the cart decides them.
    case command(CartCommand)
    /// The cart's answer to one command, the only way a phone learns whether its command took.
    case commandResult(CartCommandResultMessage)
    case error(CartRemoteError)
    case ping

    private enum CodingKeys: String, CodingKey { case kind, payload }
    private enum Kind: String, Codable { case challenge, hello, helloAck, snapshot, command, commandResult, error, ping }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawKind = try container.decode(String.self, forKey: .kind)
        guard let kind = Kind(rawValue: rawKind) else { throw CartProtocolError.unsupportedMessage(rawKind) }
        switch kind {
        case .challenge:
            let challenge = try container.decode(CartChallenge.self, forKey: .payload)
            try challenge.validateVersion()
            self = .challenge(challenge)
        case .hello:
            let hello = try container.decode(CartHello.self, forKey: .payload)
            try hello.validateVersion()
            self = .hello(hello)
        case .helloAck: self = .helloAck(try container.decode(CartHelloAck.self, forKey: .payload))
        case .snapshot: self = .snapshot(try container.decode(CartSnapshot.self, forKey: .payload))
        case .command: self = .command(try container.decode(CartCommand.self, forKey: .payload))
        case .commandResult: self = .commandResult(try container.decode(CartCommandResultMessage.self, forKey: .payload))
        case .error: self = .error(try container.decode(CartRemoteError.self, forKey: .payload))
        case .ping: self = .ping
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .challenge(let value):
            try container.encode(Kind.challenge, forKey: .kind)
            try container.encode(value, forKey: .payload)
        case .hello(let value):
            try container.encode(Kind.hello, forKey: .kind)
            try container.encode(value, forKey: .payload)
        case .helloAck(let value):
            try container.encode(Kind.helloAck, forKey: .kind)
            try container.encode(value, forKey: .payload)
        case .snapshot(let value):
            try container.encode(Kind.snapshot, forKey: .kind)
            try container.encode(value, forKey: .payload)
        case .command(let value):
            try container.encode(Kind.command, forKey: .kind)
            try container.encode(value, forKey: .payload)
        case .commandResult(let value):
            try container.encode(Kind.commandResult, forKey: .kind)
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
