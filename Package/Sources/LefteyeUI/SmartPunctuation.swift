import AppKit

struct SmartPunctuation {
    struct Replacement: Equatable {
        let start: Int
        let text: String
    }

    private static let opensAfter = Set("([{<\u{2014}\u{2013}/".unicodeScalars)
    private static let emDash = "\u{2014}"

    let opening: String
    let closing: String
    let singleOpening: String
    let singleClosing: String

    init(locale: Locale = .autoupdatingCurrent) {
        opening = locale.quotationBeginDelimiter ?? "\u{201C}"
        closing = locale.quotationEndDelimiter ?? "\u{201D}"
        singleOpening = locale.alternateQuotationBeginDelimiter ?? "\u{2018}"
        singleClosing = locale.alternateQuotationEndDelimiter ?? "\u{2019}"
    }

    func replacement(typing typed: String, at location: Int, in text: NSString) -> Replacement? {
        let previous = location > 0 ? text.substring(with: text.rangeOfComposedCharacterSequence(at: location - 1)).last : nil
        switch typed {
        case "\"": return Replacement(start: location, text: opens(after: previous) ? opening : closing)
        case "'": return Replacement(start: location, text: opens(after: previous) ? singleOpening : singleClosing)
        default: return dash(typing: typed, at: location, in: text)
        }
    }

    private func opens(after previous: Character?) -> Bool {
        guard let previous else { return true }
        if previous.isWhitespace || previous.isNewline { return true }
        return previous.unicodeScalars.allSatisfy { Self.opensAfter.contains($0) } || String(previous) == opening
            || String(previous) == singleOpening
    }

    private func dash(typing typed: String, at location: Int, in text: NSString) -> Replacement? {
        guard let next = typed.first, typed.count == 1, next == " " || next.isLetter || next.isNumber, location >= 2,
            text.substring(with: NSRange(location: location - 2, length: 2)) == "--"
        else { return nil }
        let lineStart = text.lineRange(for: NSRange(location: location - 2, length: 0)).location
        let before = text.substring(with: NSRange(location: lineStart, length: location - 2 - lineStart))
        guard before.last != "-", before.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        return Replacement(start: location - 2, text: Self.emDash + typed)
    }
}

extension PageTextView {
    override func insertText(_ string: Any, replacementRange: NSRange) {
        guard usesSmartPunctuation, let typed = string as? String, typed.count == 1, !hasMarkedText(), let text = textStorage?.string else {
            return super.insertText(string, replacementRange: replacementRange)
        }
        let target = replacementRange.location == NSNotFound ? selectedRange() : replacementRange
        let source = text as NSString
        guard let replacement = SmartPunctuation().replacement(typing: typed, at: target.location, in: source),
            !page.showsCode(in: NSRange(location: replacement.start, length: NSMaxRange(target) - replacement.start))
        else { return super.insertText(string, replacementRange: replacementRange) }
        super.insertText(replacement.text, replacementRange: NSRange(location: replacement.start, length: NSMaxRange(target) - replacement.start))
    }

    override func setSpellingState(_ value: Int, range: NSRange) {
        guard value == 0 || !page.showsCode(in: range) else { return }
        super.setSpellingState(value, range: range)
    }
}
