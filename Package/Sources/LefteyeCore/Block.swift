public struct Block: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case heading(Int), paragraph, code(language: String?), table, image
        case html, rule, frontMatter, linkDefinitions
    }

    public enum Container: Equatable, Sendable {
        case quote, callout(Callout)
        case bullet(first: Bool), ordered(Int, first: Bool), task(done: Bool, first: Bool)
    }

    public let kind: Kind
    public let containers: [Container]
    public let range: Range<Int>

    public init(kind: Kind, containers: [Container], range: Range<Int>) {
        self.kind = kind
        self.containers = containers
        self.range = range
    }
}

public enum Callout: String, Sendable {
    case note, tip, important, warning, caution
}
