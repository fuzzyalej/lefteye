import Foundation
import LefteyeCore
import Testing

@testable import LefteyeCommand

@Suite struct TextFileTests {
    static let samples: [[UInt8]] = [
        [],
        Array("# Hi\n\nthere".utf8),
        Array("été ñ 日本".utf8),
        [0xEF, 0xBB, 0xBF] + Array("# Hi".utf8),
        [0xFF, 0xFE, 0x23, 0x00, 0x20, 0x00, 0x48, 0x00],
        [0xFE, 0xFF, 0x00, 0x23, 0x00, 0x48],
        [0xFF, 0xFE, 0x00, 0x00],
        [0xFF, 0xFE, 0x23],
        [0xFF, 0xFE, 0x00, 0xD8, 0x41, 0x00],
        [0x63, 0x61, 0x66, 0xE9],
        [0x81, 0x8D, 0x41],
        [0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 13, 0xFF, 0xD8],
        [0x41, 0x00, 0x42],
        [0xEF, 0xBB, 0xBF, 0x00],
        [0x23, 0x00, 0x20, 0x00],
    ]

    @Test func textMatchesWhatTheDocumentAccepts() {
        for sample in Self.samples {
            let data = Data(sample)
            let accepted = !SourceText(data: data).text.utf8.contains(0)
            #expect(TextFile.isText(data) == accepted, "\(sample)")
        }
    }

    @Test func plainTextAndBinary() {
        #expect(TextFile.isText(Data("just words".utf8)))
        #expect(TextFile.isText(Data()))
        #expect(!TextFile.isText(Data([0x89, 0x50, 0x4E, 0x47, 0, 0])))
    }

    @Test func filesOnDisk() throws {
        let root = try TemporaryFolder()
        let manager = FileManager.default
        let readme = root.url.appendingPathComponent("README")
        try Data("# Read me\n".utf8).write(to: readme)
        let notes = root.url.appendingPathComponent("notes.txt")
        try Data("plain".utf8).write(to: notes)
        let picture = root.url.appendingPathComponent("picture.md")
        try Data([0x89, 0x50, 0x4E, 0x47, 0, 0]).write(to: picture)
        let folder = root.url.appendingPathComponent("folder")
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        let link = root.url.appendingPathComponent("link")
        try manager.createSymbolicLink(atPath: link.path, withDestinationPath: "README")

        #expect(TextFile.check(readme) == .text)
        #expect(TextFile.check(notes) == .text)
        #expect(TextFile.check(link) == .text)
        #expect(TextFile.check(picture) == .notText)
        #expect(TextFile.check(folder) == .folder)
        #expect(TextFile.check(root.url.appendingPathComponent("gone.md")) == .missing)
        #expect(TextFile.check(URL(fileURLWithPath: "/dev/null")) == .notText)
    }

    @Test func unreadableFileIsReported() throws {
        let root = try TemporaryFolder()
        let secret = root.url.appendingPathComponent("secret.md")
        try Data("hidden".utf8).write(to: secret)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: secret.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: secret.path) }
        #expect(TextFile.check(secret) == .unreadable)
    }
}
