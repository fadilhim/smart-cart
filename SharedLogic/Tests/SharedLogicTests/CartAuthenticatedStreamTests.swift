import Foundation
import Testing
@testable import SharedLogic

private func stream() throws -> CartAuthenticatedStream {
    try CartAuthenticatedStream(invitationSecret: Data(repeating: 1, count: 32), connectionSalt: Data(repeating: 2, count: 32), direction: .phoneToCart)
}

@Test func authenticatedFrameRoundTrip() throws {
    var sender = try stream()
    var receiver = try stream()
    let frame = try CartMessageFraming.encode(.ping)
    #expect(try receiver.open(sender.seal(frame)) == frame)
}

@Test func tamperedCiphertextRejected() throws {
    var sender = try stream()
    var receiver = try stream()
    var frame = try sender.seal(Data([1, 2]))
    frame[8] ^= 1
    #expect(throws: CartAuthenticatedStreamError.authenticationFailed) { try receiver.open(frame) }
}

@Test func replayedCounterRejected() throws {
    var sender = try stream()
    var receiver = try stream()
    let frame = try sender.seal(Data([1]))
    _ = try receiver.open(frame)
    #expect(throws: CartAuthenticatedStreamError.unexpectedCounter) { try receiver.open(frame) }
}

@Test func outOfOrderCounterRejected() throws {
    var sender = try stream()
    var receiver = try stream()
    _ = try sender.seal(Data([1]))
    let second = try sender.seal(Data([2]))
    #expect(throws: CartAuthenticatedStreamError.unexpectedCounter) { try receiver.open(second) }
}
