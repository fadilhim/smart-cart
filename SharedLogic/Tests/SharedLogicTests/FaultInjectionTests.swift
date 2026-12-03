import Foundation
import Testing
@testable import SharedLogic

// Fault injection over the real protocol, crypto and cart core: the framing, the handshake machine, the
// authenticated stream and the command processor are used exactly as the apps use them. Only the transport is
// hostile, and it is hostile synchronously, so nothing here sleeps or reads a real clock.

// MARK: - Fixtures

/// Everything a case pins so it is repeatable: identities, the clock, the secret and the catalog.
private enum Fixture {
    static let sessionID = uuid(0x51)
    static let cartID = uuid(0xCA)
    static let phoneID = uuid(0x40)
    static let invitationID = uuid(0x1A)
    /// The only clock in this file. No case reads `Date()`.
    static let now = Date(timeIntervalSince1970: 1_000)
    static let secret = Data(repeating: 0x11, count: 32)

    static func uuid(_ marker: UInt8) -> UUID {
        UUID(uuid: (marker, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, marker))
    }

    static func invitation() -> PairingInvitation {
        PairingInvitation(invitationID: invitationID, cartPeerID: cartID, secret: secret, issuedAt: now, expiresAt: now.addingTimeInterval(90))
    }

    static func productID(_ index: Int) -> ProductID {
        ProductID("SKU-\(index)")
    }

    static func commandID(_ index: Int) -> UUID {
        uuid(UInt8(index))
    }

    /// Fifty products, so one session can fill the cart to `maximumDistinctLines` without a rejection.
    static func catalog() throws -> Catalog {
        try Catalog(products: (0..<50).map { index in
            CatalogProduct(productID: productID(index), displayName: "Product \(index)", unitPrice: Money(amount: 1_000 + index * 250))
        })
    }
}

// MARK: - The hostile link

/// A hostile transport over already-produced frames. It only rearranges bytes: no socket, no clock, so every fault
/// it injects happens synchronously and identically on every run.
private enum HostileLink {
    /// The honest delivery: one frame arrives whole.
    static func intact(_ stage: HandshakeStage, _ frame: Data) -> [Data] {
        [frame]
    }

    /// Cuts `frame` after each position, keeping the remainder as the last group. Positions outside the frame are
    /// ignored, so a caller can enumerate every boundary without special-casing the ends.
    static func split(_ frame: Data, at positions: [Int]) -> [Data] {
        var groups: [Data] = []
        var start = 0
        for position in positions.sorted() where position > start && position < frame.count {
            groups.append(Data(frame[start..<position]))
            start = position
        }
        groups.append(Data(frame[start...]))
        return groups
    }

    /// The same bytes twice: a link that retransmits.
    static func duplicate(_ frame: Data) -> [Data] {
        [frame, frame]
    }

    /// Drops the frame at `index`, keeping the rest in order.
    static func drop(_ frames: [Data], at index: Int) -> [Data] {
        frames.enumerated().filter { $0.offset != index }.map(\.element)
    }

    /// Swaps the first two frames, so a newer frame arrives before an older one.
    static func reorderFirstTwo(_ frames: [Data]) -> [Data] {
        guard frames.count >= 2 else { return frames }
        var reordered = frames
        reordered.swapAt(0, 1)
        return reordered
    }

    /// Flips the low bit of the byte at `offset`, leaving the frame's shape and every other byte intact.
    static func corrupt(_ frame: Data, at offset: Int) -> Data {
        var corrupted = frame
        let index = corrupted.index(corrupted.startIndex, offsetBy: offset)
        corrupted[index] ^= 0x01
        return corrupted
    }
}

/// SplitMix64. A fixed seed makes the chunk sizes look random while staying identical on every run.
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// The group sizes `randomChunks` cuts this data into.
private extension Data {
    func chunkSizes(seed: UInt64) -> [Int] {
        randomChunks(self, seed: seed).map(\.count)
    }
}

/// Hands `bytes` over in pseudo-random groups of one to seven bytes, the way a busy link delivers a stream.
private func randomChunks(_ bytes: Data, seed: UInt64) -> [Data] {
    var generator = SeededGenerator(seed: seed)
    var groups: [Data] = []
    var start = 0
    while start < bytes.count {
        let size = Int.random(in: 1...7, using: &generator)
        let end = min(start + size, bytes.count)
        groups.append(Data(bytes[start..<end]))
        start = end
    }
    return groups
}

/// One of the three handshake frames, so a case can name which frame it breaks.
enum HandshakeStage: String, CaseIterable, Hashable, Sendable {
    case challenge, hello, ack

    /// The longest a frame of this stage can be.
    ///
    /// A frame's width is fixed except for one thing: the JSON encoder escapes each `/` in a base64 salt or proof as
    /// `\/`, and which characters the random salts encode to changes between runs. Base64 of 32 bytes never exceeds
    /// 44 characters, and all-`0xFF` bytes are all `/`, so a frame built from them bounds every real frame of this
    /// stage from above. Splitting is covered up to this bound, so every boundary of every real frame is covered
    /// however the salts happen to encode.
    var maximumFrameLength: Int {
        referenceFrame.count
    }

    /// A frame of this shape built from the widest possible field values, used only to bound the split positions.
    var referenceFrame: Data {
        let widest = Data(repeating: 0xFF, count: 32)
        let challenge = CartChallenge(cartPeerID: Fixture.cartID, sessionID: Fixture.sessionID, challenge: widest, cartSalt: widest)
        let message: CartProtocolMessage
        switch self {
        case .challenge:
            message = .challenge(challenge)
        case .hello:
            message = .hello(CartHello(role: .phone, peerID: Fixture.phoneID, invitationID: Fixture.invitationID, sessionID: Fixture.sessionID, challenge: widest, phoneSalt: widest, pairingProof: widest))
        case .ack:
            message = .helloAck(CartHelloAck(sessionID: Fixture.sessionID, revision: 0, cartProof: widest))
        }
        // A fixed, in-memory message: an encode failure here is broken test infrastructure, not a test outcome.
        return try! CartMessageFraming.encode(message)
    }
}

/// One split point under test: a stage's frame cut after byte `position`.
struct SplitCase: Sendable, CustomTestStringConvertible {
    let stage: HandshakeStage
    let position: Int

    var testDescription: String {
        "\(stage.rawValue) split after byte \(position)"
    }
}

private let splitCases: [SplitCase] = HandshakeStage.allCases.flatMap { stage in
    (1...stage.maximumFrameLength).map { SplitCase(stage: stage, position: $0) }
}

private enum RigError: Error, CustomStringConvertible {
    case expectedChallenge, expectedHello, expectedAck, missingChallenge

    var description: String {
        switch self {
        case .expectedChallenge: "the cart's first message was not a challenge"
        case .expectedHello: "the phone's answer to a challenge was not a hello"
        case .expectedAck: "the cart's answer to a hello was not an ack"
        case .missingChallenge: "no challenge was sent before the hello"
        }
    }
}

/// Drives one real challenge/hello/ack exchange over `CartMessageFraming` and `CartMessageFrameDecoder`.
///
/// `wire` decides how each produced frame reaches the peer's decoder, which is where a case injects its fault. The
/// cart's answer to a hello is the real one: a stored credential acks immediately, an invitation waits for a human.
private struct HandshakeRig {
    typealias Wire = (HandshakeStage, Data) -> [Data]

    private(set) var cart: CartConnectionMachine
    private(set) var phone: CartConnectionMachine
    private(set) var challenge: CartChallenge?
    private(set) var hello: CartHello?
    /// The frame each stage put on the wire, before the link touched it.
    private(set) var frames: [HandshakeStage: Data] = [:]

    private var cartIn = CartMessageFrameDecoder()
    private var phoneIn = CartMessageFrameDecoder()
    private let now = Fixture.now

    init(invitation: PairingInvitation?, credential: PairingCredential? = nil) {
        cart = CartConnectionMachine(role: .cart, sessionID: Fixture.sessionID, cartPeerID: Fixture.cartID, invitation: invitation, credential: credential)
        phone = CartConnectionMachine(role: .phone, sessionID: Fixture.sessionID, cartPeerID: Fixture.cartID, invitation: invitation, credential: credential, peerID: Fixture.phoneID)
    }

    /// The salt the cart sent, which keys the cart-to-phone direction on both sides.
    var cartSalt: Data? { challenge?.cartSalt }

    /// Sends the challenge and delivers it to the phone, which answers with a hello.
    mutating func sendChallenge(wire: Wire) throws {
        let message = try #require(cart.send().first)
        guard case let .challenge(value) = message else { throw RigError.expectedChallenge }
        challenge = value
        let frame = try CartMessageFraming.encode(message)
        frames[.challenge] = frame
        let reply = try #require(try phoneReceives(wire(.challenge, frame)).first)
        guard case let .hello(value) = reply else { throw RigError.expectedHello }
        hello = value
    }

    /// Sends the hello and delivers it to the cart, returning whatever the cart answered.
    mutating func sendHello(wire: Wire) throws -> [CartProtocolMessage] {
        guard let hello else { throw RigError.missingChallenge }
        let frame = try CartMessageFraming.encode(.hello(hello))
        frames[.hello] = frame
        return try cartReceives(wire(.hello, frame))
    }

    /// Sends the cart's answer and delivers it to the phone.
    mutating func sendAck(_ messages: [CartProtocolMessage], wire: Wire) throws {
        let message = try #require(messages.first)
        guard case .helloAck = message else { throw RigError.expectedAck }
        let frame = try CartMessageFraming.encode(message)
        frames[.ack] = frame
        _ = try phoneReceives(wire(.ack, frame))
    }

    /// The whole QR path: challenge, hello, human confirmation, ack.
    mutating func establish(wire: Wire = HostileLink.intact) throws {
        try sendChallenge(wire: wire)
        let replies = try sendHello(wire: wire)
        try sendAck(replies.isEmpty ? cart.confirmPairing() : replies, wire: wire)
    }

    /// Stops after the hello, where an invitation leaves the cart waiting for a human decision.
    mutating func runToConfirmation(wire: Wire = HostileLink.intact) throws {
        try sendChallenge(wire: wire)
        _ = try sendHello(wire: wire)
    }

    /// Confirms the pending phone and delivers the ack, the way a human tap does.
    mutating func confirm(wire: Wire = HostileLink.intact) throws {
        try sendAck(cart.confirmPairing(), wire: wire)
    }

    /// Refuses the pending phone, the way a human tap does.
    mutating func reject() {
        _ = cart.rejectPairing()
    }

    private mutating func phoneReceives(_ groups: [Data]) throws -> [CartProtocolMessage] {
        var replies: [CartProtocolMessage] = []
        for group in groups {
            for message in try phoneIn.feed(group) {
                replies += try phone.handle(message, now: now)
            }
        }
        return replies
    }

    private mutating func cartReceives(_ groups: [Data]) throws -> [CartProtocolMessage] {
        var replies: [CartProtocolMessage] = []
        for group in groups {
            for message in try cartIn.feed(group) {
                replies += try cart.handle(message, now: now)
            }
        }
        return replies
    }
}

/// The split cases are enumerated up to `maximumFrameLength`, so this is the test that keeps that bound honest.
@Test
func handshakeFrameLengthsAreCoveredByTheSplitCases() throws {
    var rig = HandshakeRig(invitation: Fixture.invitation())
    try rig.establish()
    for stage in HandshakeStage.allCases {
        let frame = try #require(rig.frames[stage])
        #expect(frame.count <= stage.maximumFrameLength, "\(stage.rawValue) frame is wider than the split cases cover")
    }
}

@Test(arguments: splitCases)
func handshakeCompletesWhenAFrameIsSplitAtEveryByteBoundary(_ split: SplitCase) throws {
    var rig = HandshakeRig(invitation: Fixture.invitation())
    try rig.establish { stage, frame in
        stage == split.stage ? HostileLink.split(frame, at: [split.position]) : [frame]
    }
    let frame = try #require(rig.frames[split.stage])
    #expect(frame.count <= split.stage.maximumFrameLength, "a real \(split.stage.rawValue) frame must fit the split coverage")
    #expect(rig.cart.state == .established(peerID: Fixture.phoneID))
    #expect(rig.phone.state == .established(peerID: Fixture.cartID))
}

@Test
func handshakeCompletesUnderFixedSeedRandomChunking() throws {
    let seed: UInt64 = 0xC0FF_EE12
    let reference = HandshakeStage.challenge.referenceFrame
    #expect(randomChunks(reference, seed: seed) == randomChunks(reference, seed: seed), "the same seed must cut the same bytes the same way")
    #expect(randomChunks(reference, seed: seed).map(\.count) != randomChunks(reference, seed: seed &+ 1).map(\.count), "a different seed must produce a different cut")

    var rig = HandshakeRig(invitation: Fixture.invitation())
    try rig.establish { _, frame in randomChunks(frame, seed: seed) }
    #expect(rig.cart.state == .established(peerID: Fixture.phoneID))
    #expect(rig.phone.state == .established(peerID: Fixture.cartID))
    #expect(rig.frames.values.allSatisfy { randomChunks($0, seed: seed).count > 1 }, "the seed must actually split every frame")

    // A second exchange with the same seed is cut by the same size sequence: the sizes come from the generator, not
    // from the run. Only the last group can differ, because it is truncated at the end of the frame and random salts
    // make a frame a few bytes longer or shorter from run to run.
    var again = HandshakeRig(invitation: Fixture.invitation())
    try again.establish { _, frame in randomChunks(frame, seed: seed) }
    #expect(again.cart.state == .established(peerID: Fixture.phoneID))
    for stage in HandshakeStage.allCases {
        let second = try #require(again.frames[stage]).chunkSizes(seed: seed)
        let first = try #require(rig.frames[stage]).chunkSizes(seed: seed)
        let shared = min(first.count, second.count) - 1
        #expect(second.prefix(shared) == first.prefix(shared), "\(stage.rawValue) must be cut by the same size sequence")
    }
}

// MARK: - Sealed connection under test

/// The receive half of one direction, mirroring the cart's inbound path: length-prefixed sealed frames, then
/// `CartAuthenticatedStream.open`. Any decode or authentication failure ends the connection, exactly as the apps
/// drop the peer, so bytes that arrive after a failure are dropped rather than skipped.
private struct SealedInbox {
    enum Failure: Equatable {
        case frame(CartProtocolError)
        case stream(CartAuthenticatedStreamError)
    }

    private(set) var plaintexts: [Data] = []
    private(set) var failure: Failure?

    private var stream: CartAuthenticatedStream
    private var decoder = CartSealedFrameDecoder()

    init(invitationSecret: Data, connectionSalt: Data, direction: CartStreamDirection) throws {
        stream = try CartAuthenticatedStream(invitationSecret: invitationSecret, connectionSalt: connectionSalt, direction: direction)
    }

    /// True once a failure has killed this direction. Nothing revives it: the stream has no reset, and a new
    /// connection that reused these salts would reuse nonces.
    var isDead: Bool { failure != nil }

    /// Feeds wire bytes and returns every plaintext this delivery authenticated, oldest first.
    @discardableResult
    mutating func receive(_ groups: [Data]) -> [Data] {
        guard !isDead else { return [] }
        var opened: [Data] = []
        for group in groups {
            do {
                for frame in try decoder.feed(group) {
                    let plaintext = try stream.open(frame)
                    opened.append(plaintext)
                    plaintexts.append(plaintext)
                }
            } catch let error as CartAuthenticatedStreamError {
                failure = .stream(error)
                break
            } catch let error as CartProtocolError {
                failure = .frame(error)
                break
            } catch {
                failure = .frame(.malformedMessage)
                break
            }
        }
        return opened
    }
}

/// One direction of one connection: a sender that seals each payload with the next counter, and the receiving inbox
/// keyed by the same secret, salt and direction.
private struct SealedChannel {
    private(set) var inbox: SealedInbox
    private var sender: CartAuthenticatedStream

    init(salt: Data, direction: CartStreamDirection = .phoneToCart, secret: Data = Fixture.secret) throws {
        sender = try CartAuthenticatedStream(invitationSecret: secret, connectionSalt: salt, direction: direction)
        inbox = try SealedInbox(invitationSecret: secret, connectionSalt: salt, direction: direction)
    }

    /// The outbound path: the plaintext is framed, sealed with the next counter, then length-prefixed.
    mutating func seal(bytes plaintext: Data) throws -> Data {
        try CartSealedFraming.encode(sender.seal(plaintext))
    }

    mutating func seal(_ message: CartProtocolMessage) throws -> Data {
        try seal(bytes: try CartMessageFraming.encode(message))
    }

    /// Cart commands and their results are ordinary protocol messages, so the sealed plaintext is the framed message.
    mutating func seal(_ command: CartCommand) throws -> Data {
        try seal(.command(command))
    }

    @discardableResult
    mutating func deliver(_ frame: Data) -> [Data] {
        inbox.receive([frame])
    }
}

private enum CommandChannelError: Error {
    case emptyDelivery
    case wrongMessage
}

/// Decodes the plaintexts a channel authenticated as protocol messages, in order.
private func messages(in plaintexts: [Data]) throws -> [CartProtocolMessage] {
    try plaintexts.map { try CartMessageFraming.decode($0) }
}

/// The commands among those messages: the only thing the phone is allowed to send on the sealed channel.
private func commands(in plaintexts: [Data]) throws -> [CartCommand] {
    try messages(in: plaintexts).compactMap { message in
        if case .command(let command) = message { command } else { nil }
    }
}

/// The cart side of the wire: the snapshot it publishes after an attempt, built the way `CartCommandService` builds it.
private func snapshot(of cart: Cart, sessionID: UUID = Fixture.sessionID) -> CartSnapshot {
    CartSnapshot(
        sessionID: sessionID,
        revision: cart.revision,
        cart: cart.lines.map { CartSnapshotLine(productID: $0.productID.rawValue, quantity: $0.quantity) }
    )
}

/// Applies one command the cart's way: the current cart in, the result and the cart after it out.
private func apply(_ command: CartCommand, to cart: inout Cart, using processor: inout CartCommandProcessor) -> CartCommandResult {
    let result = processor.apply(command, to: cart)
    if case let .applied(next, _) = result { cart = next }
    return result
}

/// One full phone-to-cart command: sealed, framed, delivered, authenticated, decoded and applied.
@discardableResult
private func send(_ command: CartCommand, over channel: inout SealedChannel, cart: inout Cart, processor: inout CartCommandProcessor) throws -> CartCommandResult {
    let wire = try channel.seal(command)
    let decoded = try commands(in: channel.deliver(wire))
    guard let delivered = decoded.first else { throw CommandChannelError.emptyDelivery }
    return apply(delivered, to: &cart, using: &processor)
}

@Test
func duplicatedSealedFrameIsRejectedAsReplayAndFailsTheConnection() throws {
    let salt = Data(repeating: 0x21, count: 32)
    var channel = try SealedChannel(salt: salt)
    let snapshot = CartSnapshot(sessionID: Fixture.sessionID, revision: 3, cart: [CartSnapshotLine(productID: "SKU-1", quantity: 2)])
    let plaintext = try CartMessageFraming.encode(.snapshot(snapshot))
    let frame = try channel.seal(bytes: plaintext)

    let deliveries = HostileLink.duplicate(frame)
    #expect(channel.deliver(deliveries[0]) == [plaintext])
    #expect(channel.deliver(deliveries[1]) == [])
    #expect(channel.inbox.failure == .stream(.unexpectedCounter))
    #expect(channel.inbox.isDead)

    // The failure is fatal, not skipped: traffic a live peer accepts is dropped here.
    let next = try channel.seal(.ping)
    let ping = try CartMessageFraming.encode(.ping)
    var liveTwin = try SealedChannel(salt: salt)
    let twinOpener = try liveTwin.seal(bytes: plaintext)
    #expect(liveTwin.deliver(twinOpener) == [plaintext])
    #expect(liveTwin.deliver(next) == [ping])
    #expect(channel.deliver(next) == [])
    #expect(channel.inbox.plaintexts == [plaintext])
}

@Test
func reorderedSealedFramesAreRejectedAsUnexpectedCounter() throws {
    var channel = try SealedChannel(salt: Data(repeating: 0x31, count: 32))
    let first = try channel.seal(.ping)
    let second = try channel.seal(.snapshot(CartSnapshot(sessionID: Fixture.sessionID, revision: 1)))

    for frame in HostileLink.reorderFirstTwo([first, second]) {
        _ = channel.deliver(frame)
    }
    #expect(channel.inbox.plaintexts.isEmpty)
    #expect(channel.inbox.failure == .stream(.unexpectedCounter))
}

@Test
func droppedSealedFrameRejectsTheNextFrameAndNeedsANewConnectionWithFreshSalts() throws {
    let salt = Data(repeating: 0x41, count: 32)
    var channel = try SealedChannel(salt: salt)
    let messages: [CartProtocolMessage] = [
        .ping,
        .snapshot(CartSnapshot(sessionID: Fixture.sessionID, revision: 1)),
        .snapshot(CartSnapshot(sessionID: Fixture.sessionID, revision: 2)),
    ]
    // Frame each payload once and keep the bytes: the sealed plaintext is what a receiver must get back, and the
    // encoder's key order is not something a receiver may depend on.
    var plaintexts: [Data] = []
    var frames: [Data] = []
    for message in messages {
        let plaintext = try CartMessageFraming.encode(message)
        plaintexts.append(plaintext)
        frames.append(try channel.seal(bytes: plaintext))
    }

    let delivered = HostileLink.drop(frames, at: 1)
    #expect(channel.deliver(delivered[0]) == [plaintexts[0]])
    #expect(channel.deliver(delivered[1]) == [])
    #expect(channel.inbox.failure == .stream(.unexpectedCounter))
    #expect(channel.inbox.isDead)

    // No in-band repair: re-sending the lost frame does not revive the connection.
    #expect(channel.deliver(frames[1]) == [])
    #expect(channel.inbox.failure == .stream(.unexpectedCounter))

    // Recovery is a new connection with fresh salts: same secret, new salt, counters restart from zero.
    var recovered = try SealedChannel(salt: Data(repeating: 0x42, count: 32))
    let resent = try recovered.seal(bytes: plaintexts[1])
    #expect(recovered.deliver(resent) == [plaintexts[1]])
    #expect(recovered.inbox.isDead == false)

    // A fresh salt is not cosmetic: it derives a different key, so a frame sealed at counter zero under the old salt
    // is refused by the new connection instead of being decrypted with the old key.
    var oldSalt = try SealedChannel(salt: salt)
    let oldSaltFirstFrame = try oldSalt.seal(.ping)
    var freshSalt = try SealedChannel(salt: Data(repeating: 0x43, count: 32))
    #expect(freshSalt.deliver(oldSaltFirstFrame) == [])
    #expect(freshSalt.inbox.failure == .stream(.authenticationFailed))
}

@Test
func corruptedCiphertextFailsAuthenticationAndYieldsNoPlaintext() throws {
    let salt = Data(repeating: 0x61, count: 32)
    var channel = try SealedChannel(salt: salt)
    let plaintext = try CartMessageFraming.encode(.snapshot(CartSnapshot(sessionID: Fixture.sessionID, revision: 4)))
    let frame = try channel.seal(bytes: plaintext)

    // Layout: four length bytes, eight counter bytes, then ciphertext, then the sixteen-byte tag.
    let corrupted = HostileLink.corrupt(frame, at: 4 + 8 + 2)
    #expect(corrupted != frame)
    #expect(channel.deliver(corrupted) == [])
    #expect(channel.inbox.failure == .stream(.authenticationFailed))
    #expect(channel.inbox.plaintexts.isEmpty)

    // The genuine frame still opens on a healthy receiver, so the tampered bytes never stood in for plaintext.
    var healthy = try SealedChannel(salt: salt)
    #expect(healthy.deliver(frame) == [plaintext])

    // The tag is authenticated too.
    var tagTampered = try SealedChannel(salt: salt)
    #expect(tagTampered.deliver(HostileLink.corrupt(frame, at: frame.count - 1)) == [])
    #expect(tagTampered.inbox.failure == .stream(.authenticationFailed))

    // A tampered counter is refused before any decryption happens.
    var counterTampered = try SealedChannel(salt: salt)
    #expect(counterTampered.deliver(HostileLink.corrupt(frame, at: 11)) == [])
    #expect(counterTampered.inbox.failure == .stream(.unexpectedCounter))
}

@Test
func truncatedFrameBuffersInsteadOfEmittingAPartialMessageAndZeroLengthIsRejected() throws {
    let message = CartProtocolMessage.snapshot(CartSnapshot(sessionID: Fixture.sessionID, revision: 5, cart: [CartSnapshotLine(productID: "SKU-7", quantity: 3)]))
    let frame = try CartMessageFraming.encode(message)

    // A partial frame is buffered: the decoder answers nothing rather than a half message.
    var messageDecoder = CartMessageFrameDecoder()
    #expect(try messageDecoder.feed(Data(frame.prefix(2))).isEmpty)
    #expect(try messageDecoder.feed(Data(frame.dropFirst(2).prefix(5))).isEmpty)
    #expect(try messageDecoder.feed(Data(frame.dropFirst(7))) == [message])

    // The same for a sealed frame, and the outer splitter: a short read yields no frame at all, then exactly one.
    var sender = try CartAuthenticatedStream(invitationSecret: Fixture.secret, connectionSalt: Data(repeating: 0x71, count: 32), direction: .phoneToCart)
    let sealed = try sender.seal(try CartMessageFraming.encode(.ping))
    let wire = try CartSealedFraming.encode(sealed)
    var sealedDecoder = CartSealedFrameDecoder()
    #expect(try sealedDecoder.feed(Data(wire.dropLast())).isEmpty)
    #expect(try sealedDecoder.feed(Data(wire.suffix(1))) == [sealed])
    var outerDecoder = CartOuterFrameDecoder()
    #expect(try outerDecoder.feed(Data(wire.prefix(6))).isEmpty)
    #expect(try outerDecoder.feed(Data(wire.dropFirst(6))) == [sealed])

    // A zero-length frame is refused by every splitter rather than buffered forever.
    #expect(throws: CartProtocolError.malformedMessage) {
        var decoder = CartMessageFrameDecoder()
        _ = try decoder.feed(Data([0, 0, 0, 0]))
    }
    #expect(throws: CartProtocolError.malformedMessage) {
        var decoder = CartSealedFrameDecoder()
        _ = try decoder.feed(Data([0, 0, 0, 0]))
    }
    #expect(throws: CartProtocolError.malformedMessage) {
        var decoder = CartOuterFrameDecoder()
        _ = try decoder.feed(Data([0, 0, 0, 0]))
    }
}

@Test
func spentInvitationRefusesAReplayWhileTheCredentialReconnectsWithFreshSalts() throws {
    var store = PairingInvitationStore(sessionID: Fixture.sessionID)
    let invitation = store.issue(cartPeerID: Fixture.cartID, now: Fixture.now)

    // First connection: the real handshake, then the QR is burned the way `CartServer.confirmPairing` does it.
    var first = HandshakeRig(invitation: invitation)
    try first.runToConfirmation()
    let firstHello = try #require(first.hello)
    let firstCartSalt = try #require(first.cartSalt)
    try store.consume(firstHello, cartSalt: firstCartSalt, now: Fixture.now)
    let credential = try #require(store.credential)
    try first.confirm()
    #expect(first.cart.state == .established(peerID: Fixture.phoneID))
    #expect(first.phone.state == .established(peerID: Fixture.cartID))

    // Second connection with the same invitation. The machine has no memory of a spent QR (its `invitationSpent`
    // flag only covers a second hello on the same connection), so the store is what refuses the replay.
    var replay = HandshakeRig(invitation: invitation)
    try replay.runToConfirmation()
    let replayHello = try #require(replay.hello)
    let replayCartSalt = try #require(replay.cartSalt)
    #expect(replay.cart.state == .awaitingCartConfirmation(peerID: Fixture.phoneID))
    #expect(throws: PairingError.reused) {
        try store.consume(replayHello, cartSalt: replayCartSalt, now: Fixture.now)
    }
    replay.reject()
    #expect(replay.cart.state == .failed(.unauthorized))
    #expect(replay.frames[.ack] == nil)
    #expect(replay.phone.state == .awaitingHello)

    // The first hello is bound to its own challenge and salts, so replaying it onto another cart fails its proof.
    var replayedCart = CartConnectionMachine(role: .cart, sessionID: Fixture.sessionID, cartPeerID: Fixture.cartID, invitation: invitation, credential: nil)
    _ = replayedCart.send()
    #expect(throws: CartHandshakeError.invalidProof) {
        try replayedCart.handle(.hello(firstHello), now: Fixture.now)
    }
    #expect(replayedCart.state == .failed(.invalidProof))

    // The credential path still connects, and it does so with salts this connection generated.
    var reconnect = HandshakeRig(invitation: nil, credential: credential)
    try reconnect.establish()
    #expect(reconnect.cart.state == .established(peerID: Fixture.phoneID))
    #expect(reconnect.phone.state == .established(peerID: Fixture.cartID))
    let reconnectHello = try #require(reconnect.hello)
    #expect(try #require(reconnect.cartSalt) != firstCartSalt)
    #expect(reconnectHello.phoneSalt != firstHello.phoneSalt)
}

@Test
func duplicateCommandYieldsOneMutationAndOneDuplicateResult() throws {
    var processor = CartCommandProcessor(catalog: try Fixture.catalog())
    var cart = try Cart()
    var channel = try SealedChannel(salt: Data(repeating: 0x81, count: 32))
    let command = CartCommand(id: Fixture.commandID(7), expectedRevision: 0, kind: .add(productID: Fixture.productID(7), quantity: 2, source: .phoneRequest))

    // A byte-for-byte duplicate of the same outer frame is a stream replay and is rejected, so a command that really
    // arrives twice is one the sender sealed twice: same payload, fresh counter.
    let first = try send(command, over: &channel, cart: &cart, processor: &processor)
    let second = try send(command, over: &channel, cart: &cart, processor: &processor)

    guard case let .applied(appliedCart, receipt) = first, case let .duplicate(currentCart, duplicateReceipt) = second else {
        Issue.record("expected one applied and one duplicate, got \(first) and \(second)")
        return
    }
    #expect(appliedCart.revision == 1)
    #expect(currentCart == appliedCart)
    #expect(duplicateReceipt == receipt)
    #expect(receipt.appliedRevision == 1)
    #expect(cart.quantity(of: Fixture.productID(7)) == 2)
    #expect(cart.revision == 1)
    #expect(processor.journal.count == 1)
}

@Test
func retriedCommandAfterALostReplyReturnsTheOriginalReceipt() throws {
    var processor = CartCommandProcessor(catalog: try Fixture.catalog())
    var cart = try Cart()
    var channel = try SealedChannel(salt: Data(repeating: 0xA1, count: 32))
    let add = CartCommand(id: Fixture.commandID(1), expectedRevision: 0, kind: .add(productID: Fixture.productID(1), quantity: 3, source: .phoneRequest))
    let later = CartCommand(id: Fixture.commandID(2), expectedRevision: 1, kind: .add(productID: Fixture.productID(1), quantity: 5, source: .phoneRequest))

    let first = try send(add, over: &channel, cart: &cart, processor: &processor)
    // The reply to `first` is lost, so the phone retries it after the cart has moved on.
    let movedOn = try send(later, over: &channel, cart: &cart, processor: &processor)
    let retried = try send(add, over: &channel, cart: &cart, processor: &processor)

    guard case let .applied(_, receipt) = first, case let .applied(movedCart, _) = movedOn, case let .duplicate(currentCart, originalReceipt) = retried else {
        Issue.record("expected applied, applied, duplicate, got \(first), \(movedOn) and \(retried)")
        return
    }
    #expect(receipt.appliedRevision == 1)
    #expect(movedCart.revision == 2)
    #expect(currentCart == movedCart)
    #expect(originalReceipt == receipt)
    #expect(cart.quantity(of: Fixture.productID(1)) == 8)
    #expect(cart.revision == 2)
    #expect(processor.journal.count == 2)
}

@Test
func staleRevisionCommandIsRejectedWithTheCurrentRevisionAndLeavesTheCartUnchanged() throws {
    var processor = CartCommandProcessor(catalog: try Fixture.catalog())
    var cart = try Cart()
    var channel = try SealedChannel(salt: Data(repeating: 0xB1, count: 32))
    let newer = CartCommand(id: Fixture.commandID(9), expectedRevision: 0, kind: .add(productID: Fixture.productID(9), quantity: 4, source: .barcodeScan))
    // Built against revision 0, delivered after the cart reached revision 1.
    let stale = CartCommand(id: Fixture.commandID(10), expectedRevision: 0, kind: .remove(productID: Fixture.productID(9), quantity: 1, source: .phoneRequest))

    guard case .applied = try send(newer, over: &channel, cart: &cart, processor: &processor) else {
        Issue.record("expected the newer command to apply")
        return
    }
    let afterNewer = cart
    let result = try send(stale, over: &channel, cart: &cart, processor: &processor)

    guard case let .rejected(rejection, rejectedCart) = result else {
        Issue.record("expected the stale command to be rejected, got \(result)")
        return
    }
    #expect(rejection == .staleRevision(current: 1))
    #expect(rejectedCart == afterNewer)
    #expect(cart == afterNewer)
    #expect(cart.revision == 1)
    #expect(cart.quantity(of: Fixture.productID(9)) == 4)
    #expect(processor.journal.count == 1)
}

@Test
func fiftyCommandsInOneSessionKeepEveryInvariant() throws {
    let catalog = try Fixture.catalog()
    var processor = CartCommandProcessor(catalog: catalog)
    var cart = try Cart()
    var channel = try SealedChannel(salt: Data(repeating: 0xC1, count: 32))
    var applied = 0

    for index in 0..<50 {
        let command = CartCommand(
            id: Fixture.commandID(index),
            expectedRevision: cart.revision,
            kind: .add(productID: Fixture.productID(index), quantity: index + 1, source: .barcodeScan)
        )
        let result = try send(command, over: &channel, cart: &cart, processor: &processor)
        guard case let .applied(next, receipt) = result else {
            Issue.record("command \(index) was not applied: \(result)")
            return
        }
        applied += 1
        #expect(next == cart)
        #expect(receipt.appliedRevision == UInt64(applied))
        #expect(cart.revision == UInt64(applied))
    }

    #expect(applied == 50)
    #expect(cart.revision == 50)
    #expect(cart.lines.count == CartCommandProcessor.maximumDistinctLines)
    #expect(cart.lines.allSatisfy { CartCommandProcessor.quantityRange.contains($0.quantity) })
    #expect(Set(cart.lines.map(\.productID)).count == cart.lines.count)
    #expect(processor.journal.count == 50)

    // The total is whole rupiah and computed without overflow, so it matches an independent sum.
    let expected = (0..<50).reduce(0) { total, index in total + (1_000 + index * 250) * (index + 1) }
    #expect(try cart.total(in: catalog) == Money(amount: expected))
}

/// The cart's answer as the phone reads it: framed, sealed with the cart's stream, then opened and decoded.
private func phoneReceivesResult(_ result: CartCommandResultMessage, over channel: inout SealedChannel) throws -> CartCommandResultMessage {
    let frame = try channel.seal(.commandResult(result))
    let opened = channel.deliver(frame)
    guard let first = try messages(in: opened).first, case .commandResult(let decoded) = first else {
        throw CommandChannelError.wrongMessage
    }
    return decoded
}

@Test
func lostCommandResultThenRetryOnAFreshConnectionAnswersDuplicateWithTheOriginalReceipt() throws {
    var processor = CartCommandProcessor(catalog: try Fixture.catalog())
    var cart = try Cart()
    let command = CartCommand(id: Fixture.commandID(3), expectedRevision: 0, kind: .add(productID: Fixture.productID(3), quantity: 2, source: .phoneRequest))

    // First connection: the phone sends the command, the cart applies it and seals the answer, and the answer never
    // reaches the phone.
    var up = try SealedChannel(salt: Data(repeating: 0xD1, count: 32), direction: .phoneToCart)
    var down = try SealedChannel(salt: Data(repeating: 0xD2, count: 32), direction: .cartToPhone)
    let first = try send(command, over: &up, cart: &cart, processor: &processor)
    guard case let .applied(appliedCart, receipt) = first else {
        Issue.record("expected the command to apply, got \(first)")
        return
    }
    let lost = try down.seal(.commandResult(CartCommandResultMessage(commandID: command.id, result: first, snapshot: snapshot(of: appliedCart))))
    #expect(!lost.isEmpty)
    #expect(down.inbox.plaintexts.isEmpty, "the result was lost, so the phone never authenticated it")

    // The phone still holds revision 0: the snapshot that proves the change never arrived. A result lost on a sealed
    // stream also kills that stream, because the receiver's counter is now behind, so the retry happens on a new
    // connection with fresh salts, exactly as a reconnect does.
    var reconnectedUp = try SealedChannel(salt: Data(repeating: 0xD3, count: 32), direction: .phoneToCart)
    var reconnectedDown = try SealedChannel(salt: Data(repeating: 0xD4, count: 32), direction: .cartToPhone)
    let retried = try send(command, over: &reconnectedUp, cart: &cart, processor: &processor)
    guard case let .duplicate(currentCart, duplicateReceipt) = retried else {
        Issue.record("expected the retry to be answered as a duplicate, got \(retried)")
        return
    }
    let duplicateAnswer = try phoneReceivesResult(
        CartCommandResultMessage(commandID: command.id, result: retried, snapshot: snapshot(of: currentCart)),
        over: &reconnectedDown
    )

    // The phone is told the change is in the cart exactly once, and the snapshot it resyncs from is the cart after it.
    #expect(duplicateAnswer.outcome == .duplicate)
    #expect(duplicateAnswer.snapshot == snapshot(of: currentCart))
    #expect(duplicateAnswer.snapshot?.revision == 1)
    #expect(duplicateReceipt == receipt)
    #expect(cart.quantity(of: Fixture.productID(3)) == 2, "a retried command must not apply twice")
    #expect(cart.revision == 1)
    #expect(processor.journal.count == 1)
}
