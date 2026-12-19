import Foundation

enum ImageLocation: Equatable {
    case file(URL)
    case data(Data)
    case remote(URL)
    case none

    init(_ source: String, relativeTo folder: URL?) {
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        switch Self.scheme(of: text) {
        case "data": self = Self.decoded(text).map(Self.data) ?? .none
        case "http", "https": self = Self.web(text)
        case "file": self = Self.file(URL(string: text)?.path ?? "", in: nil)
        case .some: self = .none
        case nil: self = text.hasPrefix("//") ? Self.web("https:" + text) : Self.file(text, in: folder)
        }
    }

    private static func scheme(of text: String) -> String? {
        guard let colon = text.firstIndex(of: ":") else { return nil }
        let scheme = text[..<colon]
        guard scheme.count > 1, scheme.first?.isLetter == true,
            scheme.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) })
        else { return nil }
        return scheme.lowercased()
    }

    private static func web(_ text: String) -> ImageLocation {
        guard let url = URL(string: text), url.host()?.isEmpty == false else { return .none }
        return .remote(url)
    }

    private static func file(_ path: String, in folder: URL?) -> ImageLocation {
        let withoutQuery = String(path.prefix { $0 != "?" && $0 != "#" })
        let candidates = [path.removingPercentEncoding, path, withoutQuery.removingPercentEncoding, withoutQuery]
        for case let candidate? in candidates where !candidate.isEmpty && !candidate.utf8.contains(0) {
            guard candidate.hasPrefix("/") || folder != nil else { continue }
            let base = folder.map { URL(filePath: $0.path, directoryHint: .isDirectory) }
            let url = URL(filePath: candidate, directoryHint: .notDirectory, relativeTo: base).standardizedFileURL
            guard let local = LocalPath(url.path) else { continue }
            if local.isReadableFile { return .file(URL(filePath: local.path)) }
        }
        return .none
    }

    private static func decoded(_ text: String) -> Data? {
        guard let comma = text.firstIndex(of: ",") else { return nil }
        let body = String(text[text.index(after: comma)...])
        let plain = body.removingPercentEncoding ?? body
        guard text[..<comma].lowercased().hasSuffix(";base64") else { return Data(plain.utf8) }
        return Data(base64Encoded: plain, options: .ignoreUnknownCharacters)
    }
}

struct LocalPath {
    private static let automountedFolders = ["/net", "/Network"]
    private static let mostLinks = 32

    let path: String

    init?(_ path: String) {
        var pending = path.split(separator: "/").map(String.init)[...]
        var resolved: [String] = []
        var links = 0
        while let component = pending.popFirst() {
            switch component {
            case "", ".": continue
            case "..":
                _ = resolved.popLast()
                continue
            default: break
            }
            let next = "/" + (resolved + [component]).joined(separator: "/")
            guard !Self.isAutomounted(next) else { return nil }
            var status = stat()
            guard lstat(next, &status) == 0 else { return nil }
            guard status.st_mode & S_IFMT == S_IFLNK else {
                resolved.append(component)
                continue
            }
            links += 1
            guard links <= Self.mostLinks, let target = try? FileManager.default.destinationOfSymbolicLink(atPath: next) else { return nil }
            if target.hasPrefix("/") { resolved = [] }
            pending = (target.split(separator: "/").map(String.init) + pending)[...]
        }
        self.path = "/" + resolved.joined(separator: "/")
    }

    private static func isAutomounted(_ path: String) -> Bool {
        automountedFolders.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    var isReadableFile: Bool {
        var status = stat()
        guard stat(path, &status) == 0 else { return false }
        return status.st_mode & S_IFMT == S_IFREG && status.st_flags & UInt32(SF_DATALESS) == 0
    }
}

extension String {
    var shortImageSource: String {
        guard lowercased().hasPrefix("data:") else { return removingPercentEncoding ?? self }
        return String(prefix { $0 != "," && $0 != ";" })
    }
}
