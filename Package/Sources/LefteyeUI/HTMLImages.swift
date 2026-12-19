import Foundation

enum HTMLLength: Hashable, Sendable {
    case points(CGFloat)
    case share(CGFloat)

    init?(_ text: String?) {
        guard let text = text?.trimmingCharacters(in: .whitespaces).lowercased(), !text.isEmpty else { return nil }
        let isShare = text.hasSuffix("%")
        let number = text.prefix { $0.isNumber || $0 == "." }
        let unit = text.dropFirst(number.count)
        guard let value = Double(number), value > 0, isShare || unit.isEmpty || unit == "px" else { return nil }
        self = isShare ? .share(CGFloat(value) / 100) : .points(CGFloat(value))
    }

    func resolved(in available: CGFloat) -> CGFloat {
        switch self {
        case .points(let points): points
        case .share(let share): available * share
        }
    }
}

struct HTMLImage: Hashable, Sendable {
    let source: String
    let alt: String
    let width: HTMLLength?
    let height: HTMLLength?

    func size(natural: CGSize, available: CGFloat, limit: CGFloat) -> CGSize {
        let largest = max(1, available, natural.width, natural.height) * limit
        let clamped = { (length: CGFloat) in min(largest, length >= 1 ? length : 1) }
        let width = width.map { clamped($0.resolved(in: available)) }
        let height = height.flatMap { if case .points(let points) = $0 { clamped(points) } else { nil } }
        switch (width, height) {
        case (let width?, let height?): return CGSize(width: width, height: height)
        case (let width?, nil): return CGSize(width: width, height: clamped(width * natural.height / max(1, natural.width)))
        case (nil, let height?): return CGSize(width: clamped(height * natural.width / max(1, natural.height)), height: height)
        case (nil, nil): return natural
        }
    }
}

enum HTMLImages: Equatable {
    case single(HTMLImage)
    case lines([[HTMLImage]], isCentered: Bool)

    init?(_ html: String) {
        var scanner = HTMLScanner(html)
        var lines: [[HTMLImage]] = [[]]
        var wrapper: String?
        var isCentered = false
        var linkDepth = 0
        var isClosed = false
        while let token = scanner.next() {
            guard !isClosed else { return nil }
            switch token {
            case .space: continue
            case .open(let name, let attributes, _) where name == "p" || name == "div":
                guard wrapper == nil, lines == [[]], attributes["align"]?.lowercased() == "center" else { return nil }
                wrapper = name
                isCentered = true
            case .close(let name) where name == wrapper:
                guard linkDepth == 0 else { return nil }
                isClosed = true
            case .open("a", _, let isEmpty):
                guard linkDepth == 0, !isEmpty else { return nil }
                linkDepth = 1
            case .close("a"):
                guard linkDepth == 1 else { return nil }
                linkDepth = 0
            case .open("br", _, _):
                guard linkDepth == 0 else { return nil }
                lines.append([])
            case .open("img", let attributes, _):
                guard let source = attributes["src"], !source.isEmpty else { return nil }
                let image = HTMLImage(
                    source: source, alt: attributes["alt"] ?? "", width: HTMLLength(attributes["width"]), height: HTMLLength(attributes["height"]))
                lines[lines.count - 1].append(image)
            default: return nil
            }
        }
        guard linkDepth == 0, wrapper == nil || isClosed else { return nil }
        while lines.last?.isEmpty == true, lines.count > 1 { lines.removeLast() }
        let images = lines.flatMap { $0 }
        guard !images.isEmpty else { return nil }
        if wrapper == nil, lines.count == 1, images.count == 1 {
            self = .single(images[0])
        } else {
            self = .lines(lines, isCentered: isCentered)
        }
    }

    var sources: [String] {
        switch self {
        case .single(let image): [image.source]
        case .lines(let lines, _): lines.flatMap { $0.map(\.source) }
        }
    }
}

private struct HTMLScanner {
    enum Token {
        case space, invalid
        case open(String, [String: String], isEmpty: Bool)
        case close(String)
    }

    private static let entities = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "]

    private let units: [UInt16]
    private var position = 0

    init(_ text: String) {
        units = Array(text.utf16)
    }

    mutating func next() -> Token? {
        guard position < units.count else { return nil }
        if units[position].isSpace || startsEntity("&nbsp;") {
            while position < units.count, units[position].isSpace || startsEntity("&nbsp;") {
                position += units[position] == 0x26 ? 6 : 1
            }
            return .space
        }
        if starts("<!--") {
            guard let end = find("-->", from: position + 4) else { return fail() }
            position = end + 3
            return .space
        }
        guard units[position] == 0x3C else { return fail() }
        position += 1
        let isClosing = position < units.count && units[position] == 0x2F
        if isClosing { position += 1 }
        let name = word().lowercased()
        guard !name.isEmpty else { return fail() }
        var attributes: [String: String] = [:]
        while true {
            skipSpace()
            guard position < units.count else { return fail() }
            if units[position] == 0x3E {
                position += 1
                return isClosing ? .close(name) : .open(name, attributes, isEmpty: false)
            }
            if starts("/>") {
                position += 2
                return isClosing ? fail() : .open(name, attributes, isEmpty: true)
            }
            let key = word().lowercased()
            guard !key.isEmpty, !isClosing else { return fail() }
            skipSpace()
            guard position < units.count, units[position] == 0x3D else {
                if attributes[key] == nil { attributes[key] = "" }
                continue
            }
            position += 1
            skipSpace()
            guard let value = value() else { return fail() }
            if attributes[key] == nil { attributes[key] = Self.decoded(value) }
        }
    }

    private mutating func fail() -> Token? {
        position = units.count
        return .invalid
    }

    private func starts(_ text: String) -> Bool {
        let pattern = Array(text.utf16)
        return position + pattern.count <= units.count && Array(units[position..<(position + pattern.count)]) == pattern
    }

    private func startsEntity(_ text: String) -> Bool {
        let pattern = Array(text.utf16)
        guard position + pattern.count <= units.count else { return false }
        return String(decoding: units[position..<(position + pattern.count)], as: UTF16.self).lowercased() == text
    }

    private func find(_ text: String, from start: Int) -> Int? {
        let pattern = Array(text.utf16)
        let last = units.count - pattern.count
        guard start >= 0, start <= last else { return nil }
        return (start...last).first { units[$0..<($0 + pattern.count)].elementsEqual(pattern) }
    }

    private mutating func skipSpace() {
        while position < units.count, units[position].isSpace { position += 1 }
    }

    private mutating func word() -> String {
        let start = position
        while position < units.count, units[position].isNameUnit { position += 1 }
        return String(decoding: units[start..<position], as: UTF16.self)
    }

    private mutating func value() -> String? {
        guard position < units.count else { return nil }
        let quote = units[position]
        if quote == 0x22 || quote == 0x27 {
            guard let end = units[(position + 1)...].firstIndex(of: quote) else { return nil }
            defer { position = end + 1 }
            return String(decoding: units[(position + 1)..<end], as: UTF16.self)
        }
        let start = position
        while position < units.count, !units[position].isSpace, units[position] != 0x3E { position += 1 }
        return position > start ? String(decoding: units[start..<position], as: UTF16.self) : nil
    }

    private static func decoded(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        var rest = text[...]
        while let ampersand = rest.firstIndex(of: "&") {
            result += rest[..<ampersand]
            let tail = rest[rest.index(after: ampersand)...]
            if let semicolon = tail.prefix(longestEntity).firstIndex(of: ";"), let entity = entity(String(tail[..<semicolon])) {
                result += entity
                rest = tail[tail.index(after: semicolon)...]
            } else {
                result += "&"
                rest = tail
            }
        }
        return result + rest
    }

    private static let longestEntity = 32

    private static func entity(_ name: String) -> String? {
        guard name.hasPrefix("#") else { return entities[name.lowercased()] }
        let isHex = name.dropFirst().first.map { $0 == "x" || $0 == "X" } ?? false
        let digits = name.dropFirst(isHex ? 2 : 1)
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && (isHex ? $0.isHexDigit : $0.isNumber) }) else { return nil }
        let value = UInt32(digits, radix: isHex ? 16 : 10)
        guard let value, value != 0, let scalar = Unicode.Scalar(value) else { return "\u{FFFD}" }
        return String(Character(scalar))
    }
}

extension UInt16 {
    fileprivate var isSpace: Bool { self == 0x20 || (0x09...0x0D).contains(self) }
    fileprivate var isNameUnit: Bool {
        (0x30...0x39).contains(self) || (0x41...0x5A).contains(self) || (0x61...0x7A).contains(self) || self == 0x2D || self == 0x5F
            || self == 0x3A
    }
}
