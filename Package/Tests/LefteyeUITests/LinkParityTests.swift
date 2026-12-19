import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor
struct LinkParityTests {
    enum Opened: Equatable {
        case url(URL)
        case document(URL)
    }

    @Test func commandClickAndVoiceOverPressMakeTheSameDecision() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try folder.write("notes/other.md", "# Other")
        try folder.write("notes.txt", "text")
        try folder.write("picture.png", "x")
        try folder.write("installer.pkg", "x")
        try folder.write("run", "\u{7F}ELF")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.url.appendingPathComponent("run").path)
        try FileManager.default.createDirectory(at: folder.url.appendingPathComponent("Tool.app/Contents"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: folder.url.appendingPathComponent("tool.md"), withDestinationURL: folder.url.appendingPathComponent("Tool.app"))
        let resolved = { (path: String) in folder.url.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath() }
        let cases: [(String, LinkTarget)] = [
            ("https://example.com/a", .web(URL(string: "https://example.com/a")!)),
            ("mailto:a@b.c", .web(URL(string: "mailto:a@b.c")!)),
            ("javascript:alert(1)", .none),
            ("JavaScript:alert(document.cookie)", .none),
            ("x-evil://a", .none),
            ("https://user:secret@example.com/", .none),
            ("file:///System/Applications/Calculator.app", .none),
            ("file:///Applications/Calculator.app", .none),
            (folder.url.appendingPathComponent("Tool.app").absoluteString, .none),
            ("Tool.app", .none),
            ("./Tool.app/Contents", .none),
            ("tool.md", .none),
            ("installer.pkg", .none),
            ("run", .none),
            ("notes/other.md", .document(resolved("notes/other.md"))),
            ("./notes/../notes.txt", .document(resolved("notes.txt"))),
            ("notes/other.md#top", .document(resolved("notes/other.md"))),
            ("picture.png", .file(resolved("picture.png"))),
            ("missing.md", .none),
            ("#heading", .none),
        ]
        let source = cases.indices.map { "[L\($0)Z](\(cases[$0].0))" }.joined(separator: "\n\n") + "\n"
        let page = EditingPage(source)
        defer { page.finish() }
        let view = page.textView
        view.baseURL = folder.url
        view.accessibility.voiceOver = true
        view.trackMouse = { _ in Issue.record("The click reached the text view") }
        var opened: [Opened] = []
        view.openURL = { opened.append(.url($0)) }
        view.openDocument = { opened.append(.document($0)) }
        let children = (view as NSObject).perform(NSSelectorFromString("accessibilityAttributeValue:"), with: "AXChildren")?
            .takeUnretainedValue() as? [Any] ?? []
        let links = children.compactMap { $0 as? LinkElement }
        #expect(links.count == cases.count)
        for (index, (destination, expected)) in cases.enumerated() {
            let label = "L\(index)Z"
            #expect(LinkTarget(destination, relativeTo: folder.url) == expected, "\(destination)")
            opened = []
            view.mouseDown(with: page.mouseEvent(at: page.point(at: page.location(of: label)), modifierFlags: .command))
            let clicked = opened
            let element = try #require(links.first { $0.accessibilityLabel() == label }, "\(destination)")
            opened = []
            let pressed = element.accessibilityPerformPress()
            #expect(opened == clicked, "\(destination)")
            #expect(clicked == Self.opened(for: expected), "\(destination)")
            #expect(pressed == (expected != .none), "\(destination)")
        }
        #expect(page.source == source)
        #expect(page.model.activeIndex == nil)
    }

    private static func opened(for target: LinkTarget) -> [Opened] {
        switch target {
        case .web(let url), .file(let url): [.url(url)]
        case .document(let url): [.document(url)]
        case .none: []
        }
    }
}
