import Foundation

/// Encodes a message as a four-byte big-endian length followed by UTF-8 JSON, capped at 64 KiB.
public enum CartMessageFraming {
    public static let maximumFrameSize = 64 * 1024

    public static func encode(_ message: CartProtocolMessage) throws -> Data {
        let body = try JSONEncoder().encode(message)
        guard body.count <= maximumFrameSize else { throw CartProtocolError.frameTooLarge }
        let count = UInt32(body.count)
        var frame = Data([UInt8(count >> 24), UInt8((count >> 16) & 255), UInt8((count >> 8) & 255), UInt8(count & 255)])
        frame.append(body)
        return frame
    }

    /// Decodes one whole frame, length prefix included, as produced by `encode`.
    public static func decode(_ frame: Data) throws -> CartProtocolMessage {
        guard frame.count >= 4 else { throw CartProtocolError.malformedMessage }
        let declared = frame.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
        let body = frame.dropFirst(4)
        guard declared == body.count else { throw CartProtocolError.malformedMessage }
        return try decodeBody(Data(body))
    }

    /// Decodes one frame body: the bytes after the four-byte length. Callers that already split a stream into
    /// outer frames use this so a body is not framed twice.
    public static func decodeBody(_ body: Data) throws -> CartProtocolMessage {
        do {
            return try JSONDecoder().decode(CartProtocolMessage.self, from: body)
        } catch let error as CartProtocolError {
            throw error
        } catch {
            throw CartProtocolError.malformedMessage
        }
    }
}

/// Splits a byte stream into outer frames: four-byte big-endian length, then the body.
///
/// The payload is never interpreted here, because what a frame means can change between two frames of the same
/// read: a phone reads the handshake as plaintext and every frame after the ack as sealed. A decoder that parsed
/// a whole read at once would misread those trailing bytes.
public struct CartOuterFrameDecoder {
    private var buffer = Data()

    public init() {}

    /// Appends `bytes` and returns every whole frame now available, oldest first. A partial frame stays buffered
    /// for the next call, so the caller can step frame by frame and change how it reads the frame in between.
    public mutating func feed(_ bytes: Data) throws -> [Data] {
        buffer.append(bytes)
        var frames: [Data] = []
        while buffer.count >= 4 {
            let length = buffer.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
            guard length > 0 else { throw CartProtocolError.malformedMessage }
            // Sealed frames are the largest frames on the wire, so this bound covers both kinds.
            guard length <= CartSealedFraming.maximumSealedFrameSize else { throw CartProtocolError.frameTooLarge }
            guard buffer.count >= 4 + length else { break }
            let bodyStart = buffer.index(buffer.startIndex, offsetBy: 4)
            let bodyEnd = buffer.index(bodyStart, offsetBy: length)
            frames.append(Data(buffer[bodyStart..<bodyEnd]))
            buffer.removeSubrange(buffer.startIndex..<bodyEnd)
        }
        return frames
    }

    /// Forgets any partial frame. Any error on the stream is fatal, so this is only for a fresh connection.
    public mutating func reset() {
        buffer.removeAll(keepingCapacity: true)
    }
}

/// Incrementally parses bounded length-prefixed cart messages. Discard the decoder after any error.
public struct CartMessageFrameDecoder {
    private var header = Data()
    private var body = Data()
    private var expectedLength: Int?

    public init() {}

    public mutating func feed(_ bytes: Data) throws -> [CartProtocolMessage] {
        var messages: [CartProtocolMessage] = []
        var offset = bytes.startIndex
        while offset < bytes.endIndex {
            if expectedLength == nil {
                let amount = min(4 - header.count, bytes.distance(from: offset, to: bytes.endIndex))
                let end = bytes.index(offset, offsetBy: amount)
                header.append(contentsOf: bytes[offset..<end])
                offset = end
                guard header.count == 4 else { continue }
                let length = header.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                header.removeAll(keepingCapacity: true)
                guard length <= CartMessageFraming.maximumFrameSize else { throw CartProtocolError.frameTooLarge }
                guard length > 0 else { throw CartProtocolError.malformedMessage }
                expectedLength = Int(length)
            }
            guard let expectedLength else { continue }
            let amount = min(expectedLength - body.count, bytes.distance(from: offset, to: bytes.endIndex))
            let end = bytes.index(offset, offsetBy: amount)
            body.append(contentsOf: bytes[offset..<end])
            offset = end
            if body.count == expectedLength {
                guard String(data: body, encoding: .utf8) != nil else { throw CartProtocolError.malformedMessage }
                do {
                    messages.append(try JSONDecoder().decode(CartProtocolMessage.self, from: body))
                } catch let error as CartProtocolError {
                    throw error
                } catch {
                    throw CartProtocolError.malformedMessage
                }
                body.removeAll(keepingCapacity: true)
                self.expectedLength = nil
            }
        }
        return messages
    }
}
