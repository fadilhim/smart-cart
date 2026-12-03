import Foundation

/// Frames already-sealed connection payloads. It never parses them; the bytes go to
/// `CartAuthenticatedStream.open` once the handshake is established.
public enum CartSealedFraming {
    /// A sealed frame is at most the plaintext cap plus the stream's eight-byte counter and sixteen-byte tag.
    public static let maximumSealedFrameSize = CartMessageFraming.maximumFrameSize + 28

    public static func encode(_ sealed: Data) throws -> Data {
        guard !sealed.isEmpty else { throw CartProtocolError.malformedMessage }
        guard sealed.count <= maximumSealedFrameSize else { throw CartProtocolError.frameTooLarge }
        let count = UInt32(sealed.count)
        var frame = Data([UInt8(count >> 24), UInt8((count >> 16) & 255), UInt8((count >> 8) & 255), UInt8(count & 255)])
        frame.append(sealed)
        return frame
    }
}

/// Incrementally parses bounded length-prefixed sealed frames. Discard the decoder after any error.
public struct CartSealedFrameDecoder {
    private var header = Data()
    private var body = Data()
    private var expectedLength: Int?

    public init() {}

    public mutating func feed(_ bytes: Data) throws -> [Data] {
        var frames: [Data] = []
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
                guard length <= CartSealedFraming.maximumSealedFrameSize else { throw CartProtocolError.frameTooLarge }
                guard length > 0 else { throw CartProtocolError.malformedMessage }
                expectedLength = Int(length)
            }
            guard let expectedLength else { continue }
            let amount = min(expectedLength - body.count, bytes.distance(from: offset, to: bytes.endIndex))
            let end = bytes.index(offset, offsetBy: amount)
            body.append(contentsOf: bytes[offset..<end])
            offset = end
            if body.count == expectedLength {
                frames.append(body)
                body.removeAll(keepingCapacity: true)
                self.expectedLength = nil
            }
        }
        return frames
    }
}
