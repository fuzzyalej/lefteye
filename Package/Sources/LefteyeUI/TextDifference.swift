struct TextDifference {
    struct Edit: Equatable {
        let range: Range<Int>
        let replacement: String
    }

    private static let longestComparison = 1_000

    static func edits(from old: String, to new: String) -> [Edit] {
        let before = Array(old.unicodeScalars)
        let after = Array(new.unicodeScalars)
        let shared = min(before.count, after.count)
        var start = 0
        while start < shared, before[start] == after[start] { start += 1 }
        var end = 0
        while end < shared - start, before[before.count - 1 - end] == after[after.count - 1 - end] { end += 1 }
        let removed = before[start..<(before.count - end)]
        let added = after[start..<(after.count - end)]
        guard !removed.isEmpty || !added.isEmpty else { return [] }
        let offset = before[..<start].utf16Length
        guard !removed.isEmpty, !added.isEmpty, removed.count <= longestComparison, added.count <= longestComparison else {
            return [Edit(range: offset..<(offset + removed.utf16Length), replacement: added.text)]
        }
        return smallEdits(from: removed, to: added, at: offset)
    }

    private static func smallEdits(
        from old: ArraySlice<Unicode.Scalar>, to new: ArraySlice<Unicode.Scalar>, at offset: Int
    ) -> [Edit] {
        let difference = Array(new).difference(from: Array(old))
        var removals: Set<Int> = []
        var insertions: Set<Int> = []
        for change in difference {
            switch change {
            case .remove(let position, _, _): removals.insert(position)
            case .insert(let position, _, _): insertions.insert(position)
            }
        }
        var edits: [Edit] = []
        var location = offset
        var before = 0
        var after = 0
        while before < old.count || after < new.count {
            let start = location
            var text = String.UnicodeScalarView()
            while removals.contains(before) || insertions.contains(after) {
                if removals.contains(before) {
                    location += UTF16.width(old[old.startIndex + before])
                    before += 1
                } else {
                    text.append(new[new.startIndex + after])
                    after += 1
                }
            }
            if location > start || !text.isEmpty { edits.append(Edit(range: start..<location, replacement: String(text))) }
            guard before < old.count else { continue }
            location += UTF16.width(old[old.startIndex + before])
            before += 1
            after += 1
        }
        return edits
    }
}

extension Collection<Unicode.Scalar> {
    fileprivate var utf16Length: Int {
        reduce(0) { $0 + UTF16.width($1) }
    }

    fileprivate var text: String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: self)
        return String(view)
    }
}
