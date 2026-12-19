import Markdown

public struct LinkDefinitions: Equatable, Sendable {
    private struct Definition: Sendable {
        let label: [UInt8]
        let destination: [UInt8]?

        var link: String {
            let destination = InlineContent.indentingLines(destination ?? [])
            return "[x](" + String(decoding: destination, as: UTF8.self) + " )\n\n"
        }
    }

    public static let none = LinkDefinitions(blocks: [], in: "")

    let standIns: String
    private let destinations: [String]

    var longestStandIn: Int { String(max(0, destinations.count - 1)).utf8.count }

    public init(blocks: [Block], in source: String) {
        var definitions = blocks.filter { $0.kind == .linkDefinitions }.flatMap { Self.definitions(in: BlockLines($0, in: source)) }
        var destinations = Self.destinations(of: definitions)
        if destinations == nil {
            definitions.removeAll { Nesting($0.link).depth > Nesting.maximumDepth / 2 }
            destinations = Self.destinations(of: definitions)
        }
        self.destinations = destinations ?? []
        standIns = destinations == nil ? "" : definitions.enumerated().map { position, definition in
            String(decoding: InlineContent.indentingLines(definition.label), as: UTF8.self) + ": \(position)\n\n"
        }.joined()
    }

    func destination(for standIn: String?) -> String? {
        guard let position = standIn.flatMap({ Int($0) }), destinations.indices.contains(position) else { return nil }
        return destinations[position]
    }

    private static func definitions(in lines: BlockLines) -> [Definition] {
        let bytes = lines.inlineContent().bytes
        var scanner = LinkScanner(bytes)
        var definitions: [Definition] = []
        while let definition = scanner.nextDefinition() {
            definitions.append(Definition(label: Array(bytes[definition.label]), destination: definition.destination.map { Array(bytes[$0]) }))
        }
        return definitions
    }

    private static func destinations(of definitions: [Definition]) -> [String]? {
        guard !definitions.isEmpty else { return [] }
        return withDocument(parsing: definitions.map(\.link).joined()) { document in
            document.children.map { ($0.child(at: 0) as? Link)?.destination ?? "" }
        }
    }
}
