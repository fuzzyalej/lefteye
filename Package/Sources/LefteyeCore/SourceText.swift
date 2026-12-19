import Foundation

public enum SourceTextError: Error {
    case notRepresentable
}

public struct SourceText: Sendable {
    public let text: String

    private var byteOrderMark: [UInt8]
    private var encoding: TextEncoding
    private let endings: LineEndings

    public init(data: Data) {
        let bytes = [UInt8](data)
        let marked = TextEncoding.byteOrderMarks.first { bytes.starts(with: $0.mark) }
        let mark = marked?.mark ?? []
        let (encoding, source) = TextEncoding.detect(in: bytes.dropFirst(mark.count), marked: marked?.encoding)
        let (normalized, endings) = LineEndings.normalize(Array(source.utf8))
        self.text = String(decoding: normalized, as: UTF8.self)
        self.byteOrderMark = mark
        self.encoding = encoding
        self.endings = endings
    }

    public func convertedToUTF8() -> SourceText {
        var converted = self
        converted.encoding = .utf8
        converted.byteOrderMark = byteOrderMark == [0xEF, 0xBB, 0xBF] ? byteOrderMark : []
        return converted
    }

    public func encode(_ edited: String) throws(SourceTextError) -> Data {
        let restored = endings.restore(in: Array(edited.utf8), original: text)
        guard let payload = encoding.encode(restored) else { throw .notRepresentable }
        return Data(byteOrderMark) + payload
    }
}

private enum TextEncoding {
    case utf8, utf16LittleEndian, utf16BigEndian, windows1252, latin1

    static let byteOrderMarks: [(mark: [UInt8], encoding: TextEncoding)] = [
        ([0xEF, 0xBB, 0xBF], .utf8),
        ([0xFF, 0xFE], .utf16LittleEndian),
        ([0xFE, 0xFF], .utf16BigEndian),
    ]

    static func detect(in bytes: ArraySlice<UInt8>, marked: TextEncoding?) -> (TextEncoding, String) {
        for encoding in [marked, .utf8, .windows1252].compactMap({ $0 }) {
            if let decoded = encoding.decode(bytes) { return (encoding, decoded) }
        }
        return (.latin1, decodeLatin1(bytes))
    }

    private static func decodeLatin1(_ bytes: ArraySlice<UInt8>) -> String {
        String(String.UnicodeScalarView(bytes.map { Unicode.Scalar($0) }))
    }

    private func decode(_ bytes: ArraySlice<UInt8>) -> String? {
        switch self {
        case .utf8:
            return String(validating: bytes, as: UTF8.self)
        case .utf16LittleEndian, .utf16BigEndian:
            guard bytes.count.isMultiple(of: 2) else { return nil }
            let units = stride(from: bytes.startIndex, to: bytes.endIndex, by: 2).map { index in
                let first = UInt16(bytes[index])
                let second = UInt16(bytes[index + 1])
                return self == .utf16LittleEndian ? second << 8 | first : first << 8 | second
            }
            return String(validating: units, as: UTF16.self)
        case .windows1252:
            return String(data: Data(bytes), encoding: .windowsCP1252)
        case .latin1:
            return Self.decodeLatin1(bytes)
        }
    }

    func encode(_ utf8: [UInt8]) -> Data? {
        switch self {
        case .utf8:
            return Data(utf8)
        case .utf16LittleEndian, .utf16BigEndian:
            var bytes: [UInt8] = []
            bytes.reserveCapacity(utf8.count * 2)
            for unit in String(decoding: utf8, as: UTF8.self).utf16 {
                let low = UInt8(truncatingIfNeeded: unit)
                let high = UInt8(unit >> 8)
                bytes.append(self == .utf16LittleEndian ? low : high)
                bytes.append(self == .utf16LittleEndian ? high : low)
            }
            return Data(bytes)
        case .windows1252:
            return String(decoding: utf8, as: UTF8.self).data(using: .windowsCP1252)
        case .latin1:
            return String(decoding: utf8, as: UTF8.self).data(using: .isoLatin1)
        }
    }
}

private enum LineEnding {
    case lineFeed, carriageReturnLineFeed
}

private struct LineEndings {
    private static let carriageReturn = UInt8(ascii: "\r")
    private static let lineFeed = UInt8(ascii: "\n")

    private let perLine: [LineEnding]
    private let mostCommon: LineEnding
    private let isMixed: Bool

    private init(perLine: [LineEnding]) {
        let pairs = perLine.count { $0 == .carriageReturnLineFeed }
        let feeds = perLine.count - pairs
        self.perLine = perLine
        self.mostCommon = pairs > 0 && pairs >= feeds ? .carriageReturnLineFeed : .lineFeed
        self.isMixed = pairs > 0 && feeds > 0
    }

    static func normalize(_ bytes: [UInt8]) -> (bytes: [UInt8], endings: LineEndings) {
        var normalized: [UInt8] = []
        normalized.reserveCapacity(bytes.count)
        var perLine: [LineEnding] = []
        for byte in bytes {
            if byte == lineFeed {
                if normalized.last == carriageReturn {
                    normalized.removeLast()
                    perLine.append(.carriageReturnLineFeed)
                } else {
                    perLine.append(.lineFeed)
                }
            }
            normalized.append(byte)
        }
        return (normalized, LineEndings(perLine: perLine))
    }

    func restore(in edited: [UInt8], original: String) -> [UInt8] {
        if !isMixed && mostCommon == .lineFeed { return edited }

        let matched = isMixed ? matchedEndings(in: edited, original: Array(original.utf8)) : [:]
        var restored: [UInt8] = []
        restored.reserveCapacity(edited.count + edited.count / 16)
        var line = 0
        for byte in edited {
            if byte == Self.lineFeed {
                if matched[line, default: mostCommon] == .carriageReturnLineFeed {
                    restored.append(Self.carriageReturn)
                }
                line += 1
            }
            restored.append(byte)
        }
        return restored
    }

    private func matchedEndings(in edited: [UInt8], original: [UInt8]) -> [Int: LineEnding] {
        let oldLines = Self.terminatedLines(in: original)
        let newLines = Self.terminatedLines(in: edited)
        var removed = IndexSet()
        var inserted = IndexSet()
        for change in newLines.difference(from: oldLines) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        let keptOld = oldLines.indices.lazy.filter { !removed.contains($0) }
        let keptNew = newLines.indices.lazy.filter { !inserted.contains($0) }
        return Dictionary(uniqueKeysWithValues: zip(keptNew, keptOld.map { perLine[$0] }))
    }

    private static func terminatedLines(in bytes: [UInt8]) -> [ArraySlice<UInt8>] {
        bytes.split(separator: lineFeed, omittingEmptySubsequences: false).dropLast()
    }
}
