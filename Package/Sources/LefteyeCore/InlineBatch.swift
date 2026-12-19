import Markdown

struct InlineBatch {
    private static let sizeThatCmarkAlwaysAllows = 100_000

    struct Job: Sendable {
        let content: InlineContent
        let isActive: Bool
    }

    private let jobs: [Job?]
    private let definitions: LinkDefinitions

    init(_ jobs: [Job?], definitions: LinkDefinitions) {
        self.jobs = jobs.map { $0?.content.hasMarkup == true ? $0 : nil }
        self.definitions = definitions
    }

    func project() -> [Projection?] {
        var projections: [Projection?] = Array(repeating: nil, count: jobs.count)
        let positions = jobs.indices.filter { jobs[$0] != nil }
        guard !positions.isEmpty else { return projections }
        for (position, projection) in project([positions]) ?? project(separatingDeepJobs(positions)) ?? [] {
            projections[position] = projection
        }
        return projections
    }

    private func project(_ groups: [[Int]]) -> [(Int, Projection?)]? {
        let positions = groups
        let groups = groups.map { $0.compactMap { jobs[$0] } }
        let names = groups.map { Entities.names(in: $0.map(\.content)) }
        let texts = zip(groups, names).map { markdown(for: $0, names: $1) }
        let definitions = definitions
        let results = withDocuments(parsing: texts) { document, group in
            Self.project(groups[group], names: names[group], definitions: definitions, from: document)
        }
        if groups.count == 1, results[0] == nil { return nil }
        return zip(positions, results).flatMap { group, result in
            zip(group, result ?? Array(repeating: nil, count: group.count))
        }
    }

    private func separatingDeepJobs(_ positions: [Int]) -> [[Int]] {
        var shallow: [Int] = []
        var deep: [[Int]] = []
        for position in positions {
            let depth = jobs[position].map { Nesting(String(decoding: $0.content.bytes, as: UTF8.self)).depth } ?? 0
            if depth < Nesting.maximumDepth / 4 { shallow.append(position) } else { deep.append([position]) }
        }
        return [shallow] + deep
    }

    func markdown(for jobs: [Job], names: [String]) -> String {
        var markdown: [UInt8] = []
        for job in jobs { job.content.writeParagraph(to: &markdown) }
        for name in names { markdown.append(contentsOf: "&\(name);\n\n".utf8) }
        if jobs.contains(where: { $0.content.bytes.contains(UInt8(ascii: "[")) }) {
            markdown.append(contentsOf: definitions.standIns.utf8)
            appendPadding(to: &markdown)
        }
        return String(decoding: markdown, as: UTF8.self)
    }

    private func appendPadding(to markdown: inout [UInt8]) {
        let lookups = markdown.count { $0 == UInt8(ascii: "]") }
        let largestExpansion = lookups * definitions.longestStandIn
        guard largestExpansion > max(Self.sizeThatCmarkAlwaysAllows, markdown.count) else { return }
        markdown.append(contentsOf: repeatElement(UInt8(ascii: "x"), count: largestExpansion - markdown.count))
    }

    private static func project(
        _ jobs: [Job], names: [String], definitions: LinkDefinitions, from document: Document
    ) -> [Projection?] {
        let paragraphs = Array(document.children.prefix(jobs.count + names.count))
        guard paragraphs.count == jobs.count + names.count else { return jobs.map { _ in nil } }
        var entities = Entities()
        for (name, paragraph) in zip(names, paragraphs[jobs.count...]) {
            entities.add(name, from: paragraph)
        }
        return zip(jobs, paragraphs).map { job, paragraph in
            InlineRenderer.render(
                job.content, as: paragraph, entities: entities, definitions: definitions, isActive: job.isActive)
        }
    }
}

struct Entities: Sendable {
    private static let maximumNameLength = 32

    private var decoded: [String: String] = [:]

    static func names(in contents: [InlineContent]) -> [String] {
        var names: Set<String> = []
        for content in contents {
            for position in content.bytes.indices where content.bytes[position] == UInt8(ascii: "&") {
                name(in: content.bytes, at: position).map { _ = names.insert($0) }
            }
        }
        return names.sorted()
    }

    mutating func add(_ name: String, from paragraph: any Markup) {
        guard let text = paragraph.child(at: 0) as? Text, text.string != "&\(name);" else { return }
        decoded[name] = text.string
    }

    func decode(_ bytes: [UInt8], at position: Int) -> (text: String, count: Int)? {
        guard position + 2 < bytes.count else { return nil }
        if bytes[position + 1] == UInt8(ascii: "#") { return Self.decodeNumber(bytes, at: position) }
        guard let name = Self.name(in: bytes, at: position), let text = decoded[name] else { return nil }
        return (text, name.utf8.count + 2)
    }

    private static func name(in bytes: [UInt8], at position: Int) -> String? {
        let name = bytes[(position + 1)...].prefix(maximumNameLength + 1).prefix(while: \.isASCIILetterOrDigit)
        guard !name.isEmpty, name.endIndex < bytes.count, bytes[name.endIndex] == UInt8(ascii: ";") else { return nil }
        return String(decoding: name, as: UTF8.self)
    }

    private static func decodeNumber(_ bytes: [UInt8], at position: Int) -> (text: String, count: Int)? {
        let isHex = bytes[position + 2] | 0x20 == UInt8(ascii: "x")
        let start = position + (isHex ? 3 : 2)
        let digits = bytes[start...].prefix(9).prefix { isHex ? Character(Unicode.Scalar($0)).isHexDigit : $0.isASCIIDigit }
        guard (1...8).contains(digits.count), digits.endIndex < bytes.count, bytes[digits.endIndex] == UInt8(ascii: ";"),
            let number = UInt32(String(decoding: digits, as: UTF8.self), radix: isHex ? 16 : 10)
        else { return nil }
        let scalar = number == 0 ? nil : Unicode.Scalar(number)
        return (String(scalar ?? "\u{FFFD}"), digits.endIndex + 1 - position)
    }
}
