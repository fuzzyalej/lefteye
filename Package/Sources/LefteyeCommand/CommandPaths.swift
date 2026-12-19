import Foundation

public enum CommandPaths {
    public static let bundleIdentifier = "com.lefteye.Lefteye"

    public static func fileURL(for path: String, in folder: URL) -> URL {
        URL(fileURLWithPath: path, relativeTo: folder).absoluteURL.standardizedFileURL
    }

    public static func resolvingLinks(_ url: URL) -> URL {
        guard let resolved = realpath(url.path, nil) else { return url.standardizedFileURL }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved))
    }

    public static func containingApp(of executable: URL) -> URL? {
        var folder = executable.standardizedFileURL.deletingLastPathComponent()
        while folder.path != "/" {
            if folder.pathExtension == "app" { return folder }
            folder = folder.deletingLastPathComponent()
        }
        return nil
    }
}
