import Foundation

public enum TextFile {
    public enum Check: Equatable, Sendable {
        case text
        case missing
        case folder
        case unreadable
        case notText
    }

    public static func check(_ url: URL) -> Check {
        let manager = FileManager.default
        var isFolder: ObjCBool = false
        guard manager.fileExists(atPath: url.path, isDirectory: &isFolder) else { return .missing }
        if isFolder.boolValue { return .folder }
        let target = CommandPaths.resolvingLinks(url)
        guard (try? manager.attributesOfItem(atPath: target.path))?[.type] as? FileAttributeType == .typeRegular else {
            return .notText
        }
        guard manager.isReadableFile(atPath: target.path),
            let data = try? Data(contentsOf: target, options: .alwaysMapped)
        else { return .unreadable }
        return isText(data) ? .text : .notText
    }

    public static func isText(_ data: Data) -> Bool {
        let littleEndian = data.starts(with: [0xFF, 0xFE])
        if littleEndian || data.starts(with: [0xFE, 0xFF]) {
            let body = data.dropFirst(2)
            if let units = utf16Units(body, littleEndian: littleEndian), String(validating: units, as: UTF16.self) != nil {
                return !units.contains(0)
            }
            return !body.contains(0)
        }
        return !data.contains(0)
    }

    private static func utf16Units(_ bytes: Data, littleEndian: Bool) -> [UInt16]? {
        guard bytes.count.isMultiple(of: 2) else { return nil }
        return stride(from: bytes.startIndex, to: bytes.endIndex, by: 2).map { index in
            let first = UInt16(bytes[index])
            let second = UInt16(bytes[index + 1])
            return littleEndian ? second << 8 | first : first << 8 | second
        }
    }
}
