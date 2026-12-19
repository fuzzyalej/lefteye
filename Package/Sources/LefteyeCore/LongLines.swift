enum LongLines {
    static let shortestText = 64 * 1024
    static let shortestPiece = 512
    static let longestPiece = 2_048
    private static let spread: UInt32 = 256
    private static let window = 8

    enum Step {
        case piece(Int)
        case lineEnd(Int)
    }

    static func breaks(in units: [UInt16]) -> [Int] {
        guard units.count >= shortestText else { return [] }
        var reader = ArrayUnits(units: units)
        var breaks: [Int] = []
        var start = 0
        while start <= units.count {
            switch step(from: start, in: &reader) {
            case .piece(let position):
                breaks.append(position)
                start = position + 1
            case .lineEnd(let position):
                start = position + 1
            }
        }
        return breaks
    }

    static func step<Units: DisplayUnits>(from start: Int, in units: inout Units) -> Step {
        var position = start
        while let value = units.unit(at: position) {
            if value == .newline { return .lineEnd(position) }
            if value == .space, position - start >= shortestPiece, let next = units.unit(at: position + 1), next != .newline,
                position - start >= longestPiece || isCandidate(position, in: &units)
            {
                return .piece(position)
            }
            position += 1
        }
        return .lineEnd(position)
    }

    private static func isCandidate<Units: DisplayUnits>(_ position: Int, in units: inout Units) -> Bool {
        var hash: UInt32 = 2_166_136_261
        for offset in (position - window)..<position {
            hash = (hash ^ UInt32(units.unit(at: offset) ?? 0)) &* 16_777_619
        }
        return (hash ^ (hash >> 16)) % spread == 0
    }
}

extension UInt16 {
    static let space = UInt16(UInt8(ascii: " "))
}

protocol DisplayUnits {
    mutating func unit(at position: Int) -> UInt16?
}

struct ArrayUnits: DisplayUnits {
    let units: [UInt16]

    func unit(at position: Int) -> UInt16? {
        position < units.count ? units[position] : nil
    }
}
