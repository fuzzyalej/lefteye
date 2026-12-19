struct SourceEdits {
    private(set) var edits: [(range: Range<Int>, units: [UInt16])] = []

    var isEmpty: Bool { edits.isEmpty }

    mutating func add(_ range: Range<Int>, _ units: [UInt16]) {
        edits.append((range, units))
    }

    func moved(_ offset: Int, stickingAfter: Bool) -> Int {
        var growth = 0
        for edit in edits {
            let range = edit.range
            if range.upperBound < offset || range.upperBound == offset && (!range.isEmpty || stickingAfter) {
                growth += edit.units.count - range.count
            } else if range.lowerBound < offset {
                return range.lowerBound + growth + (stickingAfter ? edit.units.count : 0)
            } else {
                break
            }
        }
        return offset + growth
    }

    func edit(in lines: SourceLines) -> SourceEdit? {
        guard let first = edits.first, let last = edits.last else { return nil }
        var units: [UInt16] = []
        var position = first.range.lowerBound
        for edit in edits {
            units += Array(lines.text(position..<edit.range.lowerBound).utf16)
            units += edit.units
            position = edit.range.upperBound
        }
        return SourceEdit(range: first.range.lowerBound..<last.range.upperBound, replacement: String(decoding: units, as: UTF16.self))
    }

    func result(in lines: SourceLines, selection: Range<Int>) -> EditCommands.Result? {
        guard let edit = edit(in: lines) else { return nil }
        let lower = moved(selection.lowerBound, stickingAfter: selection.isEmpty)
        let upper = selection.isEmpty ? lower : moved(selection.upperBound, stickingAfter: true)
        return (edit, lower..<max(lower, upper))
    }
}

extension UInt16 {
    static let newline = UInt16(UInt8(ascii: "\n"))
    static let backslash = UInt16(UInt8(ascii: "\\"))
}
