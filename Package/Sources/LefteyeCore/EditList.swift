struct EditList {
    private var edits: [SourceEdit] = []
    private var caret: (edit: SourceEdit, length: Int)?

    mutating func remove(_ range: Range<Int>) {
        guard !range.isEmpty else { return }
        edits.append(SourceEdit(range: range, replacement: ""))
    }

    mutating func insert(_ text: String, at offset: Int) {
        replace(offset..<offset, with: text)
    }

    mutating func replace(_ range: Range<Int>, with text: String) {
        edits.append(SourceEdit(range: range, replacement: text))
    }

    mutating func replace(_ range: Range<Int>, withTyped text: String) {
        let edit = SourceEdit(range: range, replacement: text)
        edits.append(edit)
        caret = (edit, text.utf16.count)
    }

    mutating func append(_ other: EditList, movedBy distance: Int, keepsCaret: Bool = true) {
        func moved(_ edit: SourceEdit) -> SourceEdit {
            SourceEdit(range: (edit.range.lowerBound + distance)..<(edit.range.upperBound + distance), replacement: edit.replacement)
        }
        edits += other.edits.map(moved)
        if keepsCaret, let caret = other.caret { self.caret = (moved(caret.edit), caret.length) }
    }

    func removingTypedText(_ text: String) -> EditList {
        guard let caret, let index = edits.lastIndex(of: caret.edit) else { return self }
        var list = self
        let edit = SourceEdit(range: caret.edit.range, replacement: String(caret.edit.replacement.dropLast(text.count)))
        list.edits[index] = edit
        list.caret = (edit, caret.length - text.utf16.count)
        return list
    }

    func touches(_ range: Range<Int>) -> Bool {
        edits.contains { $0.range.overlaps(range) || $0.range.isEmpty && range.contains($0.range.lowerBound) }
    }

    func finished(defaultCursor: Int) -> (edits: [SourceEdit], cursor: Int) {
        var merged: [SourceEdit] = []
        var growth = 0
        var cursor: Int?
        let ordered = edits.enumerated().sorted { first, second in
            let (range, other) = (first.element.range, second.element.range)
            return (range.lowerBound, range.upperBound, first.offset) < (other.lowerBound, other.upperBound, second.offset)
        }
        for edit in ordered.map(\.element) {
            let last = merged.last
            let start = max(edit.range.lowerBound, last?.range.upperBound ?? 0)
            let range = start..<max(start, edit.range.upperBound)
            if let caret, caret.edit == edit { cursor = cursor ?? start + growth + caret.length }
            growth += edit.replacement.utf16.count - range.count
            if let last, last.range.upperBound == range.lowerBound {
                let joined = last.range.lowerBound..<range.upperBound
                merged[merged.count - 1] = SourceEdit(range: joined, replacement: last.replacement + edit.replacement)
            } else {
                merged.append(SourceEdit(range: range, replacement: edit.replacement))
            }
        }
        merged.removeAll { $0.range.isEmpty && $0.replacement.isEmpty }
        return (merged, cursor ?? merged.first?.range.lowerBound ?? defaultCursor)
    }
}
