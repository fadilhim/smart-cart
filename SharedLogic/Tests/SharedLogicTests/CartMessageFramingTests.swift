import Foundation
import Testing
@testable import SharedLogic

@Test func singleFrameRoundTrip() throws {
    let message = CartProtocolMessage.snapshot(CartSnapshot(sessionID: UUID(), revision: 0))
    var decoder = CartMessageFrameDecoder()
    #expect(try decoder.feed(CartMessageFraming.encode(message)) == [message])
}

@Test func challengeRoundTrip() throws {
    let challenge = CartChallenge(cartPeerID: UUID(), sessionID: UUID(), challenge: Data(repeating: 1, count: 32), cartSalt: Data(repeating: 2, count: 32))
    var decoder = CartMessageFrameDecoder()
    #expect(try decoder.feed(CartMessageFraming.encode(.challenge(challenge))) == [.challenge(challenge)])
}

@Test func frameSplitAtEveryByteBoundary() throws {
    let hello = CartHello(role: .phone, peerID: UUID(), invitationID: UUID(), sessionID: UUID(), challenge: Data([4]), phoneSalt: Data([5]), pairingProof: Data([1, 2, 3]))
    let frame = try CartMessageFraming.encode(.hello(hello))
    for boundary in 0...frame.count {
        var decoder = CartMessageFrameDecoder()
        let first = try decoder.feed(Data(frame.prefix(boundary)))
        let second = try decoder.feed(Data(frame.dropFirst(boundary)))
        #expect(first + second == [.hello(hello)])
    }
}

@Test func concatenatedFrames() throws {
    let ack = CartHelloAck(sessionID: UUID(), revision: 3, cartProof: Data([1, 2, 3]))
    let frame = try CartMessageFraming.encode(.ping) + CartMessageFraming.encode(.helloAck(ack))
    var decoder = CartMessageFrameDecoder()
    #expect(try decoder.feed(frame) == [.ping, .helloAck(ack)])
}

@Test func oversizedFrameRejected() throws {
    var decoder = CartMessageFrameDecoder()
    #expect(throws: CartProtocolError.frameTooLarge) { try decoder.feed(Data([0, 1, 0, 1])) }
}

@Test(arguments: [Data([0xff]), Data("garbage".utf8)])
func invalidBodyRejected(body: Data) throws {
    var frame = Data([0, 0, 0, UInt8(body.count)])
    frame.append(body)
    var decoder = CartMessageFrameDecoder()
    #expect(throws: CartProtocolError.malformedMessage) { try decoder.feed(frame) }
}

@Test(arguments: [1, 999])
func unsupportedVersionRejected(version: Int) throws {
    // 1 is the version this protocol moved away from: a peer on it would ignore `CartSnapshot.pricing` and total
    // the cart itself, so it is refused like any other version this build does not speak.
    let frame = try CartMessageFraming.encode(.hello(CartHello(version: version, role: .phone, peerID: UUID(), invitationID: UUID(), sessionID: UUID(), challenge: Data(), phoneSalt: Data(), pairingProof: Data())))
    var decoder = CartMessageFrameDecoder()
    #expect(throws: CartProtocolError.unsupportedVersion(version)) { try decoder.feed(frame) }
}

@Test func snapshotRoundTripCarriesPricing() throws {
    let pricing = try CartPricing(lines: [
        PricedLine(
            productID: ProductID("899"),
            quantity: 3,
            unitPrice: Money(amount: 8_000),
            subtotal: Money(amount: 24_000),
            discount: Money(amount: 2_400),
            total: Money(amount: 21_600)
        )
    ])
    let snapshot = CartSnapshot(
        sessionID: UUID(),
        revision: 9,
        cart: [CartSnapshotLine(productID: "899", quantity: 3)],
        pricing: pricing
    )
    let frame = try CartMessageFraming.encode(.snapshot(snapshot))
    guard case let .snapshot(carried) = try CartMessageFraming.decode(frame) else {
        Issue.record("a snapshot frame must decode to a snapshot")
        return
    }

    #expect(carried == snapshot)
    #expect(carried.pricing?.total == Money(amount: 21_600))
}

@Test func snapshotWithoutPricingIsValid() throws {
    // A cart that could not be priced is still a cart: the lines and the revision travel, and the reader is told
    // there is no total rather than deriving one. Nil pricing encodes as an absent key, which is also what a
    // snapshot without a catalog looks like.
    // The service path that produces this shape lives in the cart app, which has no test target, so this is the
    // contract it has to satisfy.
    let snapshot = CartSnapshot(
        sessionID: UUID(),
        revision: 4,
        cart: [CartSnapshotLine(productID: "899", quantity: 2)]
    )
    let frame = try CartMessageFraming.encode(.snapshot(snapshot))
    guard case let .snapshot(carried) = try CartMessageFraming.decode(frame) else {
        Issue.record("a snapshot frame must decode to a snapshot")
        return
    }

    #expect(carried == snapshot)
    #expect(carried.pricing == nil)
    #expect(carried.cart == snapshot.cart)
}

@Test func unknownMessageKindRejected() throws {
    let body = Data("{\"kind\":\"unknown\"}".utf8)
    var frame = Data([0, 0, 0, UInt8(body.count)])
    frame.append(body)
    var decoder = CartMessageFrameDecoder()
    #expect(throws: CartProtocolError.unsupportedMessage("unknown")) { try decoder.feed(frame) }
}

@Test func commandRoundTrip() throws {
    let command = CartCommand(id: UUID(), expectedRevision: 7, kind: .add(productID: ProductID("899"), quantity: 2, source: .phoneRequest))
    let frame = try CartMessageFraming.encode(.command(command))
    #expect(try CartMessageFraming.decode(frame) == .command(command))
    var decoder = CartMessageFrameDecoder()
    #expect(try decoder.feed(frame) == [.command(command)])
}

@Test func commandResultRoundTripCoversEveryOutcome() throws {
    let snapshot = CartSnapshot(sessionID: UUID(), revision: 4, cart: [CartSnapshotLine(productID: "899", quantity: 2)])
    let outcomes: [CartCommandResultMessage.Outcome] = [.applied, .duplicate, .unavailable]
        + CartCommandRejectionReason.allCases.map { CartCommandResultMessage.Outcome.rejected($0) }
    for outcome in outcomes {
        // `.unavailable` is the one outcome the cart cannot pair with a cart it vouches for.
        let message = CartCommandResultMessage(commandID: UUID(), outcome: outcome, snapshot: outcome == .unavailable ? nil : snapshot)
        let frame = try CartMessageFraming.encode(.commandResult(message))
        #expect(try CartMessageFraming.decode(frame) == .commandResult(message), "\(outcome) must survive a frame")
    }
}

@Test func unknownKindStaysRejectedWithTheCommandChannelInPlace() throws {
    let body = Data("{\"kind\":\"commandResultV2\",\"payload\":{}}".utf8)
    var frame = Data([0, 0, 0, UInt8(body.count)])
    frame.append(body)
    var decoder = CartMessageFrameDecoder()
    #expect(throws: CartProtocolError.unsupportedMessage("commandResultV2")) { try decoder.feed(frame) }
}

@Test func domainResultMapsToTheWireAnswer() throws {
    let catalog = try Catalog(products: [CatalogProduct(productID: ProductID("899"), displayName: "Milk", unitPrice: Money(amount: 5_000))])
    var processor = CartCommandProcessor(catalog: catalog)
    var cart = try Cart()
    let snapshot = CartSnapshot(sessionID: UUID(), revision: 0)

    let rejected = CartCommandResultMessage(
        commandID: UUID(),
        result: CartCommandProcessor.evaluate(
            CartCommand(expectedRevision: 4, kind: .add(productID: ProductID("899"), quantity: 1, source: .phoneRequest)),
            cart: cart,
            catalog: catalog,
            journal: CartCommandJournal()
        ),
        snapshot: snapshot
    )
    // A stale command carries no revision of its own on the wire: the snapshot is the revision a retry must expect.
    #expect(rejected.outcome == .rejected(.staleRevision))
    #expect(rejected.snapshot == snapshot)

    let command = CartCommand(id: UUID(), expectedRevision: 0, kind: .add(productID: ProductID("899"), quantity: 1, source: .phoneRequest))
    let applied = processor.apply(command, to: cart)
    if case let .applied(next, _) = applied { cart = next }
    let appliedAnswer = CartCommandResultMessage(commandID: command.id, result: applied, snapshot: snapshot)
    #expect(appliedAnswer.outcome == .applied)

    // The same command again is a duplicate: the phone treats it as success, so it maps to `.duplicate`.
    let duplicated = CartCommandResultMessage(commandID: command.id, result: processor.apply(command, to: cart), snapshot: snapshot)
    #expect(duplicated.outcome == .duplicate)
}

@Test func outerFrameDecoderKeepsAPartialFrameAndSplitsAckFromSnapshot() throws {
    let ack = CartHelloAck(sessionID: UUID(), revision: 1, cartProof: Data([1, 2, 3]))
    let snapshot = CartSnapshot(sessionID: UUID(), revision: 1, cart: [CartSnapshotLine(productID: "899", quantity: 2)])
    // The cart sends the ack and then the first sealed snapshot straight after it, so both can land in one read.
    let bytes = try CartMessageFraming.encode(.helloAck(ack)) + CartMessageFraming.encode(.snapshot(snapshot))

    var decoder = CartOuterFrameDecoder()
    // Half a frame is not a frame: it stays buffered until the rest arrives.
    #expect(try decoder.feed(Data(bytes.prefix(6))).isEmpty)
    let frames = try decoder.feed(Data(bytes.dropFirst(6)))
    #expect(frames.count == 2)
    #expect(try CartMessageFraming.decodeBody(frames[0]) == .helloAck(ack))
    #expect(try CartMessageFraming.decodeBody(frames[1]) == .snapshot(snapshot))
}

@Test func outerFrameDecoderSplitsAPlaintextAckFromASealedSnapshot() throws {
    let secret = Data(repeating: 7, count: 32)
    let salt = Data(repeating: 9, count: 32)
    let ack = CartHelloAck(sessionID: UUID(), revision: 4, cartProof: Data([1, 2, 3]))
    let snapshot = CartSnapshot(sessionID: UUID(), revision: 4, cart: [CartSnapshotLine(productID: "899", quantity: 1)])

    // What the cart puts on the wire: the plaintext ack, then the first snapshot sealed with the cart's stream.
    var cartStream = try CartAuthenticatedStream(invitationSecret: secret, connectionSalt: salt, direction: .cartToPhone)
    let sealedFrame = try CartSealedFraming.encode(try cartStream.seal(try CartMessageFraming.encode(.snapshot(snapshot))))
    let read = try CartMessageFraming.encode(.helloAck(ack)) + sealedFrame

    var decoder = CartOuterFrameDecoder()
    let frames = try decoder.feed(read)
    #expect(frames.count == 2)

    // The frame that establishes is plaintext, and the phone switches to sealed decoding for the frame after it.
    #expect(try CartMessageFraming.decodeBody(frames[0]) == .helloAck(ack))
    var phoneStream = try CartAuthenticatedStream(invitationSecret: secret, connectionSalt: salt, direction: .cartToPhone)
    #expect(try CartMessageFraming.decode(phoneStream.open(frames[1])) == .snapshot(snapshot))
}
