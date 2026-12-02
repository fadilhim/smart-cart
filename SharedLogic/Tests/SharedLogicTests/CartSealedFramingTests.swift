import Foundation
import Testing
@testable import SharedLogic

@Test func sealedFrameRoundTrip() throws {
    let sealed = Data(repeating: 6, count: 64)
    var decoder = CartSealedFrameDecoder()
    #expect(try decoder.feed(CartSealedFraming.encode(sealed)) == [sealed])
}

@Test func sealedFrameSplitAcrossFeeds() throws {
    let first = Data(repeating: 1, count: 32)
    let second = Data(repeating: 2, count: 40)
    let bytes = try CartSealedFraming.encode(first) + CartSealedFraming.encode(second)
    var decoder = CartSealedFrameDecoder()
    var frames: [Data] = []
    for byte in bytes {
        frames += try decoder.feed(Data([byte]))
    }
    #expect(frames == [first, second])
}

@Test func sealedFrameCarriesRealCiphertext() throws {
    let secret = Data(repeating: 4, count: 32)
    var sender = try CartAuthenticatedStream(invitationSecret: secret, connectionSalt: Data(repeating: 5, count: 32), direction: .phoneToCart)
    let sealed = try sender.seal(Data("hello".utf8))
    var decoder = CartSealedFrameDecoder()
    let opened = try #require(try decoder.feed(CartSealedFraming.encode(sealed)).first)
    #expect(opened == sealed)
}

@Test func emptySealedFrameRejected() throws {
    var decoder = CartSealedFrameDecoder()
    #expect(throws: CartProtocolError.malformedMessage) { try decoder.feed(Data([0, 0, 0, 0])) }
    #expect(throws: CartProtocolError.malformedMessage) { try CartSealedFraming.encode(Data()) }
}

@Test func oversizedSealedFrameRejected() throws {
    var decoder = CartSealedFrameDecoder()
    let length = UInt32(CartSealedFraming.maximumSealedFrameSize + 1)
    let header = Data([UInt8(length >> 24), UInt8((length >> 16) & 255), UInt8((length >> 8) & 255), UInt8(length & 255)])
    #expect(throws: CartProtocolError.frameTooLarge) { try decoder.feed(header) }
    #expect(throws: CartProtocolError.frameTooLarge) { try CartSealedFraming.encode(Data(repeating: 0, count: CartSealedFraming.maximumSealedFrameSize + 1)) }
}
