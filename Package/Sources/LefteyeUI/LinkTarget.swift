import AppKit
import UniformTypeIdentifiers

enum LinkTarget: Equatable {
    case web(URL)
    case document(URL)
    case file(URL)
    case none

    private static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd"]
    private static let refusedTypes: [UTType] = [.application, .executable, .script, .diskImage, .internetLocation, .aliasFile]
    private static let refusedIdentifiers: Set<String> = [
        "com.apple.installer-package-archive", "com.apple.installer-meta-package", "com.microsoft.msi-installer",
        "com.apple.mobileconfig", "com.apple.configprofile", "com.apple.shortcut", "com.apple.shortcuts.workflow-file",
        "com.sun.java-web-start", "com.apple.terminal.settings", "com.microsoft.internet-shortcut",
    ]

    init(_ destination: String, relativeTo folder: URL?) {
        let destination = destination.trimmingCharacters(in: .whitespaces)
        if let url = URL(string: destination), let scheme = url.scheme?.lowercased() {
            switch scheme {
            case "http", "https": self = Self.isWebAddress(url) ? .web(url) : .none
            case "mailto": self = .web(url)
            case "file": self = Self.isLocalHost(url.host) ? Self.local(url) : .none
            default: self = .none
            }
            return
        }
        let path = String(destination.prefix { $0 != "#" && $0 != "?" })
        guard !path.isEmpty, let decoded = path.removingPercentEncoding else {
            self = .none
            return
        }
        if decoded.hasPrefix("/") {
            self = Self.local(URL(fileURLWithPath: decoded))
        } else if let folder {
            self = Self.local(URL(fileURLWithPath: decoded, relativeTo: folder))
        } else {
            self = .none
        }
    }

    @MainActor static func openInLefteye(_ url: URL) {
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error { NSDocumentController.shared.presentError(error) }
        }
    }

    private static func isWebAddress(_ url: URL) -> Bool {
        url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    private static func isLocalHost(_ host: String?) -> Bool {
        guard let host, !host.isEmpty else { return true }
        return host.lowercased() == "localhost"
    }

    private static func local(_ url: URL) -> LinkTarget {
        let url = url.standardizedFileURL.resolvingSymlinksInPath()
        let keys: Set<URLResourceKey> = [.contentTypeKey, .isRegularFileKey, .isExecutableKey, .isAliasFileKey, .isSymbolicLinkKey]
        guard url.isFileURL, let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
            values.isSymbolicLink != true, values.isAliasFile != true
        else { return .none }
        let type = values.contentType
        if markdownExtensions.contains(url.pathExtension.lowercased()) || type?.conforms(to: .plainText) == true {
            return .document(url)
        }
        guard let type, !type.isDynamic, values.isExecutable != true, !isRefused(type) else { return .none }
        return .file(url)
    }

    private static func isRefused(_ type: UTType) -> Bool {
        refusedTypes.contains { type.conforms(to: $0) }
            || refusedIdentifiers.contains { identifier in UTType(identifier).map { type.conforms(to: $0) } ?? (type.identifier == identifier) }
    }
}
