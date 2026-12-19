import Foundation

public struct TerminalCommandLink: Sendable {
    public enum State: Equatable, Sendable {
        case installed
        case ready
        case blocked
        case foreignLink(String)
        case occupied
    }

    public enum Placement: Equatable, Sendable {
        case permanent
        case translocated
        case temporaryVolume
    }

    public enum InstallError: Error, Equatable {
        case notReady(State)
    }

    enum Occupant: Equatable {
        case nothing
        case lefteyeLink
        case otherLink(String)
        case item
    }

    public static let standardLink = URL(fileURLWithPath: "/usr/local/bin/lefteye")

    public let helper: URL
    public let link: URL

    public init(helper: URL, link: URL = TerminalCommandLink.standardLink) {
        self.helper = helper
        self.link = link
    }

    public init(app: URL) {
        self.init(helper: app.appendingPathComponent("Contents/Helpers/lefteye"))
    }

    public var placement: Placement {
        let app = CommandPaths.containingApp(of: helper) ?? helper
        let values = try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey, .volumeIsRemovableKey])
        return Self.placement(
            of: helper, readOnly: values?.volumeIsReadOnly ?? false, removable: values?.volumeIsRemovable ?? false)
    }

    static func placement(of helper: URL, readOnly: Bool, removable: Bool) -> Placement {
        if helper.pathComponents.contains("AppTranslocation") { return .translocated }
        return readOnly || removable ? .temporaryVolume : .permanent
    }

    public var administratorCommand: String {
        let folder = link.deletingLastPathComponent().path
        let linking = occupant == .lefteyeLink ? "ln -sfh" : "ln -sh"
        return "sudo mkdir -p \(Self.quoted(folder)) && sudo \(linking) \(Self.quoted(helper.path)) \(Self.quoted(link.path))"
    }

    public func state() -> State {
        switch occupant {
        case .otherLink(let destination): return .foreignLink(destination)
        case .item: return .occupied
        case .lefteyeLink where pointsToHelper: return .installed
        case .nothing, .lefteyeLink: break
        }
        let manager = FileManager.default
        var isFolder: ObjCBool = false
        let folder = link.deletingLastPathComponent().path
        guard manager.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue,
            manager.isWritableFile(atPath: folder)
        else { return .blocked }
        return .ready
    }

    public func install() throws {
        let current = state()
        guard current == .ready else { throw InstallError.notReady(current) }
        let manager = FileManager.default
        if occupant == .nothing {
            try manager.createSymbolicLink(atPath: link.path, withDestinationPath: helper.path)
            return
        }
        let temporary = link.deletingLastPathComponent().appendingPathComponent(".lefteye-\(UUID().uuidString)")
        try manager.createSymbolicLink(atPath: temporary.path, withDestinationPath: helper.path)
        guard rename(temporary.path, link.path) == 0 else {
            let code = POSIXErrorCode(rawValue: errno) ?? .EIO
            try? manager.removeItem(at: temporary)
            throw POSIXError(code)
        }
    }

    var occupant: Occupant {
        let manager = FileManager.default
        guard let attributes = try? manager.attributesOfItem(atPath: link.path) else { return .nothing }
        guard attributes[.type] as? FileAttributeType == .typeSymbolicLink else { return .item }
        let written = (try? manager.destinationOfSymbolicLink(atPath: link.path)) ?? ""
        let destination = URL(fileURLWithPath: written, relativeTo: link.deletingLastPathComponent()).absoluteURL.standardizedFileURL
        let target = manager.fileExists(atPath: link.path) ? CommandPaths.resolvingLinks(link) : destination
        return Self.isLefteyeHelper(target) ? .lefteyeLink : .otherLink(destination.path)
    }

    private var pointsToHelper: Bool {
        FileManager.default.fileExists(atPath: link.path)
            && CommandPaths.resolvingLinks(link) == CommandPaths.resolvingLinks(helper)
    }

    static func isLefteyeHelper(_ url: URL) -> Bool {
        let components = url.standardizedFileURL.pathComponents
        guard components.count > 4, components.suffix(3) == ["Contents", "Helpers", "lefteye"],
            let appName = components.dropLast(3).last, appName.hasSuffix(".app")
        else { return false }
        let app = URL(fileURLWithPath: NSString.path(withComponents: Array(components.dropLast(3))), isDirectory: true)
        guard FileManager.default.fileExists(atPath: app.path) else { return appName == "Lefteye.app" }
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard let identifier = info?["CFBundleIdentifier"] as? String else { return false }
        return identifier == CommandPaths.bundleIdentifier || identifier.hasPrefix(CommandPaths.bundleIdentifier + ".")
    }

    static func quoted(_ path: String) -> String {
        if path.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "/._-".unicodeScalars.contains($0)) }) {
            return path
        }
        if path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
            var result = "$'"
            for scalar in path.unicodeScalars {
                switch scalar {
                case "\n": result += "\\n"
                case "\t": result += "\\t"
                case "\\": result += "\\\\"
                case "'": result += "\\'"
                case _ where scalar.value < 0x20 || scalar.value == 0x7F: result += String(format: "\\x%02x", scalar.value)
                default: result.unicodeScalars.append(scalar)
                }
            }
            return result + "'"
        }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
