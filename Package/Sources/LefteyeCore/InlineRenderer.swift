import Markdown

struct InlineRenderer: MarkupWalker {
    private static let placeholderChildCount = 2

    private let content: InlineContent
    private let entities: Entities
    private let definitions: LinkDefinitions
    private var bytes: [UInt8] { content.bytes }
    private var projection: Projection
    private var position = 0
    private var styles: Set<Run.Style> = []
    private var hasFailed = false
    private var isAutolink = false
    private var openBrackets: [OpenBracket] = []
    private var imageDepth = 0
    private var alternative: [UInt8] = []

    private enum OpenBracket {
        case link, attributes
    }

    private init(_ content: InlineContent, entities: Entities, definitions: LinkDefinitions, isActive: Bool) {
        self.content = content
        self.entities = entities
        self.definitions = definitions
        projection = Projection(isActive: isActive)
    }

    static func render(
        _ content: InlineContent, as paragraph: any Markup, entities: Entities, definitions: LinkDefinitions, isActive: Bool
    ) -> Projection? {
        var renderer = InlineRenderer(content, entities: entities, definitions: definitions, isActive: isActive)
        for child in paragraph.children.dropFirst(placeholderChildCount) {
            renderer.visit(child)
        }
        return renderer.hasFailed || renderer.position != content.bytes.count ? nil : renderer.projection
    }

    static func renderPlain(_ content: InlineContent, isActive: Bool) -> Projection {
        var renderer = InlineRenderer(content, entities: Entities(), definitions: .none, isActive: isActive)
        while renderer.position < content.bytes.count {
            let line = content.bytes[renderer.position...].prefix { $0 != .lineFeed }
            let end = (line.lastIndex { !$0.isWhitespace } ?? line.startIndex - 1) + 1
            renderer.copy(renderer.position..<(isActive ? line.endIndex : end))
            renderer.position = end
            if end < content.bytes.count { renderer.addLineBreak(isHard: false) }
        }
        return renderer.projection
    }

    mutating func visitText(_ text: Text) {
        var string = text.string
        string.withUTF8 { match($0) }
    }

    mutating func visitSoftBreak(_ softBreak: SoftBreak) {
        addLineBreak(isHard: false)
    }

    mutating func visitLineBreak(_ lineBreak: LineBreak) {
        addLineBreak(isHard: true)
    }

    mutating func visitInlineCode(_ code: InlineCode) {
        let start = position
        let displayStart = projection.length
        let count = bytes[start...].prefix { $0 == UInt8(ascii: "`") }.count
        guard count > 0, let end = closingBackticks(after: start + count, count: count) else { return fail() }
        var inner = (start + count)..<end
        let isPadding = { (byte: UInt8?) in byte == UInt8(ascii: " ") || byte == .lineFeed }
        if isPadding(bytes[inner].first), isPadding(bytes[inner].last), !bytes[inner].allSatisfy(isPadding) {
            inner = (inner.lowerBound + 1)..<(inner.upperBound - 1)
        }
        guard bytes[inner].lazy.map({ $0 == .lineFeed ? UInt8(ascii: " ") : $0 }).elementsEqual(code.code.utf8) else { return fail() }
        with(.code) { $0.copyLines(inner) }
        position = end + count
        addElement(from: start, content: inner, displayedFrom: displayStart)
    }

    mutating func visitInlineHTML(_ html: InlineHTML) {
        let range = position..<(position + html.rawHTML.utf8.count)
        guard range.upperBound <= bytes.count, bytes[range].elementsEqual(html.rawHTML.utf8) else { return fail() }
        if !projection.isActive, isLineBreak(html.rawHTML) {
            replace(range, with: "\u{2028}")
        } else if !projection.isActive, imageDepth == 0, let image = HTMLImage(tag: html.rawHTML) {
            with(.htmlImage(image)) { $0.replace(range, with: "\u{FFFC}") }
        } else if imageDepth == 0 {
            with(.symbol) { $0.copyLines(range) }
        }
        position = range.upperBound
    }

    mutating func visitEmphasis(_ emphasis: Emphasis) {
        renderDelimited(emphasis, by: ["*", "_"], count: 1, .emphasis)
    }

    mutating func visitStrong(_ strong: Strong) {
        renderDelimited(strong, by: ["*", "_"], count: 2, .strong)
    }

    mutating func visitStrikethrough(_ strikethrough: Strikethrough) {
        let count = bytes[position...].prefix { $0 == UInt8(ascii: "~") }.count
        renderDelimited(strikethrough, by: ["~"], count: count, .strike)
    }

    mutating func visitLink(_ link: Link) {
        if bytes[position...].first == UInt8(ascii: "<") {
            renderAutolink(link)
        } else {
            renderBracketedLink(link)
        }
    }

    mutating func visitImage(_ image: Image) {
        let start = position
        guard take("!["), !hasFailed else { return fail() }
        if !projection.isActive { imageDepth += 1 }
        descendInto(image)
        guard take("]") else { return fail() }
        guard let source = destination(reportedAs: image.source) else { return fail() }
        guard !projection.isActive else { return }
        imageDepth -= 1
        guard imageDepth == 0 else { return }
        let style = Run.Style.image(source: source, alt: String(decoding: alternative, as: UTF8.self))
        alternative = []
        with(style) { $0.replace(start..<$0.position, with: "\u{FFFC}") }
    }

    mutating func visitInlineAttributes(_ attributes: InlineAttributes) {
        let start = position
        let displayStart = projection.length
        guard take("^[") else { return fail() }
        let contentStart = position
        descendInto(attributes)
        let contentEnd = position
        guard take("]") else { return fail() }
        scan { $0.skipAttributes() }
        addElement(from: start, content: contentStart..<contentEnd, displayedFrom: displayStart)
    }
}

extension InlineRenderer {
    private mutating func fail() {
        hasFailed = true
    }

    private mutating func take(_ text: String) -> Bool {
        guard bytes[position...].starts(with: text.utf8) else { return false }
        position += text.utf8.count
        return true
    }

    private mutating func scan<T>(_ skip: (inout LinkScanner) -> T) -> T {
        var scanner = LinkScanner(bytes, from: position)
        defer { position = scanner.position }
        return skip(&scanner)
    }

    private mutating func destination(reportedAs reported: String?) -> String? {
        scan { $0.skipLinkTarget() } ? reported ?? "" : definitions.destination(for: reported)
    }

    private mutating func renderAutolink(_ link: Link) {
        let start = position
        let displayStart = projection.length
        guard take("<") else { return fail() }
        isAutolink = true
        with(.link(link.destination ?? "")) { $0.descendInto(link) }
        isAutolink = false
        let contentEnd = position
        guard take(">") else { return fail() }
        addElement(from: start, content: (start + 1)..<contentEnd, displayedFrom: displayStart)
    }

    private mutating func renderBracketedLink(_ link: Link) {
        let start = position
        let displayStart = projection.length
        let firstRun = projection.openLink()
        guard take("[") else { return fail() }
        descendInto(link)
        let contentEnd = position
        guard take("]"), let destination = destination(reportedAs: link.destination) else { return fail() }
        projection.closeLink(.link(destination), from: firstRun)
        addElement(from: start, content: (start + 1)..<contentEnd, displayedFrom: displayStart)
    }

    private mutating func with(_ style: Run.Style, _ body: (inout InlineRenderer) -> Void) {
        let outer = styles
        styles.insert(style)
        body(&self)
        styles = outer
    }

    private mutating func renderDelimited(_ markup: any Markup, by delimiters: [String], count: Int, _ style: Run.Style) {
        let start = position
        let displayStart = projection.length
        guard !hasFailed, let delimiter = delimiters.map({ String(repeating: $0, count: count) }).first(where: { take($0) }) else {
            return fail()
        }
        with(style) { $0.descendInto(markup) }
        let contentEnd = position
        guard take(delimiter) else { return fail() }
        addElement(from: start, content: (start + count)..<contentEnd, displayedFrom: displayStart)
    }

    private mutating func addElement(from start: Int, content inner: Range<Int>, displayedFrom displayStart: Int) {
        guard imageDepth == 0 else { return }
        projection.addElement(source: content.source(start..<position), content: content.source(inner), displayedFrom: displayStart)
    }

    private mutating func copy(_ range: Range<Int>) {
        if imageDepth > 0 {
            alternative.append(contentsOf: bytes[range])
        } else {
            projection.copy(bytes[range], from: content.source(range), styles)
        }
    }

    private mutating func replace(_ range: Range<Int>, with text: String) {
        if imageDepth > 0 {
            alternative.append(contentsOf: text.utf8)
        } else {
            projection.replace(content.source(range), with: text.utf8, styles)
        }
    }

    private mutating func copyLines(_ range: Range<Int>) {
        var start = range.lowerBound
        while let newline = bytes[start..<range.upperBound].firstIndex(of: .lineFeed) {
            copy(start..<newline)
            addLineBreak(newline..<(newline + 1), isHard: false)
            start = newline + 1
        }
        copy(start..<range.upperBound)
    }

    private mutating func addLineBreak(isHard: Bool) {
        var newline = position
        while newline < bytes.count, bytes[newline].isWhitespace, bytes[newline] != .lineFeed { newline += 1 }
        if isHard, newline < bytes.count, bytes[newline] == UInt8(ascii: "\\") { newline += 1 }
        guard newline < bytes.count, bytes[newline] == .lineFeed else { return fail() }
        addLineBreak(position..<(newline + 1), isHard: isHard)
        position = newline + 1
    }

    private mutating func addLineBreak(_ range: Range<Int>, isHard: Bool) {
        guard imageDepth == 0 else { return alternative.append(UInt8(ascii: " ")) }
        let end = range.upperBound
        let source = content.source(range)
        let next = end < bytes.count ? content.source(end..<(end + 1)).lowerBound : source.upperBound
        projection.addLineBreak(source, newline: content.source((end - 1)..<end), continuingAt: next, isHard: isHard, styles)
    }

    private func closingBackticks(after start: Int, count: Int) -> Int? {
        var position = start
        while let next = bytes[position...].firstIndex(of: UInt8(ascii: "`")) {
            let end = bytes[next...].firstIndex { $0 != UInt8(ascii: "`") } ?? bytes.count
            if end - next == count { return next }
            position = end
        }
        return nil
    }

    private func isLineBreak(_ html: String) -> Bool {
        let tag = html.utf8.dropFirst()
        guard tag.prefix(2).map({ $0 | 0x20 }) == Array("br".utf8), let next = tag.dropFirst(2).first else { return false }
        return next == UInt8(ascii: ">") || next == UInt8(ascii: "/") || next.isWhitespace
    }
}

extension InlineRenderer {
    private mutating func match(_ literal: UnsafeBufferPointer<UInt8>) {
        var matched = 0
        var copied = position
        func expects(_ text: some Collection<UInt8>) -> Bool {
            literal[matched...].starts(with: text)
        }
        while matched < literal.count, !hasFailed {
            guard position < bytes.count else { return fail() }
            let byte = bytes[position]
            let next = position + 1 < bytes.count ? bytes[position + 1] : nil
            switch byte {
            case UInt8(ascii: "\\") where !isAutolink && next?.isASCIIPunctuation == true:
                guard expects(bytes[(position + 1)...(position + 1)]) else { return fail() }
                copy(copied..<position)
                addEscape()
                matched += 1
                copied = position
            case UInt8(ascii: "&"):
                guard let entity = entities.decode(bytes, at: position) else { fallthrough }
                guard expects(entity.text.utf8) else { return fail() }
                copy(copied..<position)
                replace(position..<(position + entity.count), with: entity.text)
                matched += entity.text.utf8.count
                position += entity.count
                copied = position
            default:
                guard literal[matched] == byte else { return fail() }
                matched += 1
                position += 1
                let end = position
                if !isAutolink, trackBracket(byte) {
                    copy(copied..<end)
                    copyLines(end..<position)
                    copied = position
                }
            }
        }
        copy(copied..<position)
    }

    private mutating func addEscape() {
        if projection.isActive {
            copy((position + 1)..<(position + 2))
        } else {
            replace(position..<(position + 2), with: String(Unicode.Scalar(bytes[position + 1])))
        }
        position += 2
    }

    private mutating func trackBracket(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "["):
            let followsCaret = position > 1 && bytes[position - 2] == UInt8(ascii: "^")
            openBrackets.append(followsCaret && !isEscaped(position - 2) ? .attributes : .link)
        case UInt8(ascii: "]"):
            guard openBrackets.popLast() == .attributes else { return false }
            scan { $0.skipLabel() }
            return true
        default:
            break
        }
        return false
    }

    private func isEscaped(_ position: Int) -> Bool {
        let start = (bytes[..<position].lastIndex { $0 != UInt8(ascii: "\\") } ?? -1) + 1
        return !(position - start).isMultiple(of: 2)
    }
}
