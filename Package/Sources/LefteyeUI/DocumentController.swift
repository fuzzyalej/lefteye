import AppKit
import LefteyeCore

public final class DocumentController: NSDocumentController {
    public override func typeForContents(of url: URL) throws -> String {
        try Self.contentType(of: url, systemType: super.typeForContents(of: url))
    }

    public nonisolated static func contentType(of url: URL, systemType: String? = nil) throws -> String {
        let type = try systemType ?? url.resourceValues(forKeys: [.typeIdentifierKey]).typeIdentifier ?? "public.data"
        guard !MarkdownDocument.canRead(type: type) else { return type }
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        return MarkdownDocument.isText(SourceText(data: data)) ? MarkdownDocument.plainTextType : type
    }
}
