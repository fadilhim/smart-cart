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
