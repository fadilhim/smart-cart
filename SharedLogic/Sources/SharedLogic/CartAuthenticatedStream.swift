import CryptoKit
import Foundation

/// A cart stream direction; each direction has a distinct derived key.
public enum CartStreamDirection: String, Sendable {
    case phoneToCart, cartToPhone
}

/// Errors authenticating an encrypted cart frame.
public enum CartAuthenticatedStreamError: Error, Equatable {
    case invalidKeyMaterial, invalidFrame, unexpectedCounter, authenticationFailed, counterExhausted
}

/// Encrypts application frames with ChaChaPoly. This is not TLS or a substitute for TLS.
/// The caller must authenticate a fresh, unique 32-byte connection salt for every connection;
/// reusing a salt with the same invitation secret reuses nonces and breaks confidentiality.
public struct CartAuthenticatedStream {
    private let key: SymmetricKey
    private var counter: UInt64 = 0

    public init(invitationSecret: Data, connectionSalt: Data, direction: CartStreamDirection) throws {
        guard invitationSecret.count == 32, connectionSalt.count == 32 else { throw CartAuthenticatedStreamError.invalidKeyMaterial }
        self.key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: invitationSecret), salt: connectionSalt, info: Data("smartcart-stream-v1|\(direction.rawValue)".utf8), outputByteCount: 32)
    }

    /// The eight-byte counter precedes the authenticated ciphertext and tag.
    public mutating func seal(_ frame: Data) throws -> Data {
        guard counter < UInt64.max else { throw CartAuthenticatedStreamError.counterExhausted }
        guard frame.count <= CartMessageFraming.maximumFrameSize + 4 else { throw CartAuthenticatedStreamError.invalidFrame }
        let header = counterBytes(counter)
        let nonce = try ChaChaPoly.Nonce(data: Data(repeating: 0, count: 4) + header)
        let sealed = try ChaChaPoly.seal(frame, using: key, nonce: nonce, authenticating: header)
        counter += 1
        return header + sealed.ciphertext + sealed.tag
    }

    /// Rejects replay and out-of-order counters before advancing the receive state.
    public mutating func open(_ encryptedFrame: Data) throws -> Data {
        guard counter < UInt64.max else { throw CartAuthenticatedStreamError.counterExhausted }
        guard encryptedFrame.count >= 24, encryptedFrame.count <= CartMessageFraming.maximumFrameSize + 28 else { throw CartAuthenticatedStreamError.invalidFrame }
        let bytes = Data(encryptedFrame)
        let header = Data(bytes.prefix(8))
        let receivedCounter = header.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        guard receivedCounter == counter else { throw CartAuthenticatedStreamError.unexpectedCounter }
        let nonce = try ChaChaPoly.Nonce(data: Data(repeating: 0, count: 4) + header)
        let box = try ChaChaPoly.SealedBox(nonce: nonce, ciphertext: bytes.dropFirst(8).dropLast(16), tag: bytes.suffix(16))
        let plaintext: Data
        do {
            plaintext = try ChaChaPoly.open(box, using: key, authenticating: header)
        } catch {
            throw CartAuthenticatedStreamError.authenticationFailed
        }
        counter += 1
        return plaintext
    }

    private func counterBytes(_ value: UInt64) -> Data {
        Data((0..<8).reversed().map { UInt8((value >> ($0 * 8)) & 255) })
    }
}
