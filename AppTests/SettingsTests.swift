import AppKit
import LefteyeUI
import Testing
import UniformTypeIdentifiers

@MainActor
final class FakeApps: DefaultApps {
    struct Refused: LocalizedError {
        var errorDescription: String? { "The change was refused." }
    }

    var current: URL?
    var requests: [URL] = []
    var refuses = false

    init(current: URL?) {
        self.current = current
    }

    func defaultApp(toOpen type: UTType) -> URL? {
        #expect(type == Settings.markdownType)
        return current
    }

    func makeDefaultApp(_ app: URL, toOpen type: UTType) async throws {
        #expect(type == Settings.markdownType)
        requests.append(app)
        if refuses { throw Refused() }
        current = app
    }
}

@MainActor
final class Sandbox {
    let defaults: UserDefaults
    let folder: URL
    let app: URL
    let other: URL
    let suite = "com.lefteye.tests.settings.\(UUID().uuidString)"
    private let savedOptions = MarkdownDocument.pageOptions
    private let savedAppearance = NSApplication.shared.appearance

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        folder = FileManager.default.temporaryDirectory.appending(path: "lefteye-settings-\(UUID().uuidString)", directoryHint: .isDirectory)
        app = folder.appending(path: "Lefteye.app", directoryHint: .isDirectory)
        other = folder.appending(path: "Other Editor.app", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    }

    func settings(_ apps: FakeApps? = nil) -> Settings {
        Settings(defaults: defaults, workspace: apps ?? FakeApps(current: other), app: app)
    }

    func restore() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
        MarkdownDocument.pageOptions = savedOptions
        NSApplication.shared.appearance = savedAppearance
    }
}

@MainActor @Suite(.serialized) struct SettingsTests {
    @Test func theDefaultsMatchTheSpec() throws {
        let sandbox = try Sandbox()
        defer { sandbox.restore() }
        let settings = sandbox.settings()
        #expect(settings.theme.id == Theme.plain.id)
        #expect(settings.appearance == .matchMac)
        #expect(settings.textSize == .medium)
        #expect(settings.pageWidth == .medium)
        #expect(settings.imageDimming == .inLamp)
        #expect(settings.wrapsCode)
        #expect(settings.checksSpelling)
        #expect(!settings.usesSmartPunctuation)
        #expect(!settings.opensMarkdownFiles)
        #expect(settings.webImages == .onClick)
        #expect(settings.reopening == .matchMac)
        #expect(settings.pageOptions == PageOptions())
        #expect(MarkdownDocument.pageOptions == PageOptions())
        #expect(NSApplication.shared.appearance == nil)
    }

    @Test func valuesSurviveANewSettings() throws {
        let sandbox = try Sandbox()
        defer { sandbox.restore() }
        let settings = sandbox.settings()
        let lamp = try #require(Theme.named("lamp"))
        let size = try #require(TextSize(step: 4))
        settings.theme = lamp
        settings.appearance = .dark
        settings.textSize = size
        settings.pageWidth = .wide
        settings.imageDimming = .inAllThemes
        settings.wrapsCode = false
        settings.checksSpelling = false
        settings.usesSmartPunctuation = true
        settings.webImages = .always
        settings.reopening = .never
        let again = sandbox.settings()
        #expect(again.theme.id == "lamp")
        #expect(again.appearance == .dark)
        #expect(again.textSize == size)
        #expect(again.pageWidth == .wide)
        #expect(again.imageDimming == .inAllThemes)
        #expect(!again.wrapsCode)
        #expect(!again.checksSpelling)
        #expect(again.usesSmartPunctuation)
        #expect(again.webImages == .always)
        #expect(again.reopening == .never)
        #expect(again.pageOptions == settings.pageOptions)
    }

    @Test func anUnknownThemeFallsBackToPlain() throws {
        let sandbox = try Sandbox()
        defer { sandbox.restore() }
        sandbox.defaults.set("sepia-deluxe", forKey: Settings.Key.theme)
        sandbox.defaults.set(99, forKey: Settings.Key.textSize)
        sandbox.defaults.set("enormous", forKey: Settings.Key.pageWidth)
        let settings = sandbox.settings()
        #expect(settings.theme.id == Theme.plain.id)
        #expect(settings.textSize == .medium)
        #expect(settings.pageWidth == .medium)
    }

    @Test func everySettingReachesTwoOpenWindows() throws {
        let sandbox = try Sandbox()
        defer { sandbox.restore() }
        let settings = sandbox.settings()
        let documents = try (0..<2).map { _ in try openDocument() }
        let pages = documents.compactMap { $0.windowControllers.first?.contentViewController as? PageViewController }
        try #require(pages.count == 2)
        let windows = documents.compactMap { $0.windowControllers.first?.window }
        let lamp = try #require(Theme.named("lamp"))
        let size = try #require(TextSize(step: 5))
        let changes: [(String, () -> Void, (PageOptions) -> Bool)] = [
            ("theme", { settings.theme = lamp }, { $0.theme.id == "lamp" }),
            ("text size", { settings.textSize = size }, { $0.textSize == size }),
            ("page width", { settings.pageWidth = .narrow }, { $0.pageWidth == .narrow }),
            ("dimming", { settings.imageDimming = .never }, { $0.imageDimming == .never }),
            ("code wrapping", { settings.wrapsCode = false }, { !$0.wrapsCode }),
            ("spelling", { settings.checksSpelling = false }, { !$0.checksSpelling }),
            ("smart punctuation", { settings.usesSmartPunctuation = true }, { $0.usesSmartPunctuation }),
            ("web images", { settings.webImages = .always }, { $0.loadsWebImages }),
        ]
        for (name, change, isApplied) in changes {
            #expect(pages.allSatisfy { !isApplied($0.options) }, "\(name) starts off")
            change()
            #expect(pages.allSatisfy { isApplied($0.options) }, "\(name) reaches both windows")
        }
        #expect(pages.allSatisfy { $0.options == settings.pageOptions })
        for (choice, name) in [(AppearanceChoice.dark, NSAppearance.Name.darkAqua), (.light, .aqua)] {
            settings.appearance = choice
            #expect(NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == name)
            #expect(windows.allSatisfy { $0.appearance == nil }, "\(choice) reaches both windows through the app")
        }
        settings.appearance = .matchMac
        #expect(NSApplication.shared.appearance == nil)
        for document in documents { document.close() }
    }

    @Test func aNewWindowStartsWithTheSettings() throws {
        let sandbox = try Sandbox()
        defer { sandbox.restore() }
        let settings = sandbox.settings()
        settings.theme = try #require(Theme.named("draft"))
        settings.wrapsCode = false
        let document = try openDocument()
        let page = try #require(document.windowControllers.first?.contentViewController as? PageViewController)
        #expect(page.options == settings.pageOptions)
        document.close()
    }

    @Test func alwaysLoadsWebImagesWithoutAClick() throws {
        let sandbox = try Sandbox()
        defer { sandbox.restore() }
        let settings = sandbox.settings()
        #expect(!MarkdownDocument.pageOptions.loadsWebImages)
        settings.webImages = .always
        #expect(MarkdownDocument.pageOptions.loadsWebImages)
    }

    @Test func reopeningSetsWhetherTheAppKeepsWindows() throws {
        let sandbox = try Sandbox()
        defer { sandbox.restore() }
        let key = Settings.Key.keepsWindows
        let settings = sandbox.settings()
        #expect(sandbox.defaults.persistentDomain(forName: sandbox.suite)?[key] == nil)
        settings.reopening = .always
        #expect(sandbox.defaults.object(forKey: key) as? Bool == true)
        settings.reopening = .never
        #expect(sandbox.defaults.object(forKey: key) as? Bool == false)
        _ = sandbox.settings()
        #expect(sandbox.defaults.object(forKey: key) as? Bool == false)
        settings.reopening = .matchMac
        #expect(sandbox.defaults.persistentDomain(forName: sandbox.suite)?[key] == nil)
        sandbox.defaults.set(true, forKey: key)
        _ = sandbox.settings()
        #expect(sandbox.defaults.persistentDomain(forName: sandbox.suite)?[key] == nil)
    }

    @Test func theDefaultAppSwitchShowsTheRealState() throws {
        let sandbox = try Sandbox()
        defer { sandbox.restore() }
        let apps = FakeApps(current: sandbox.app)
        let settings = sandbox.settings(apps)
        #expect(settings.opensMarkdownFiles)
        apps.current = sandbox.other
        #expect(settings.opensMarkdownFiles)
        settings.refreshDefaultApp()
        #expect(!settings.opensMarkdownFiles)
        apps.current = nil
        settings.refreshDefaultApp()
        #expect(!settings.opensMarkdownFiles)
        #expect(apps.requests.isEmpty)
    }

    @Test func turningTheDefaultAppOnAndOffRestoresThePreviousApp() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.restore() }
        let apps = FakeApps(current: sandbox.other)
        let settings = sandbox.settings(apps)
        await settings.setOpensMarkdownFiles(true)
        #expect(apps.requests == [sandbox.app])
        #expect(settings.opensMarkdownFiles)
        #expect(settings.defaultAppNote == nil)
        await settings.setOpensMarkdownFiles(true)
        #expect(apps.requests == [sandbox.app])
        await settings.setOpensMarkdownFiles(false)
        #expect(apps.requests == [sandbox.app, sandbox.other])
        #expect(!settings.opensMarkdownFiles)
        #expect(settings.defaultAppNote == nil)
        #expect(sandbox.defaults.string(forKey: Settings.Key.previousMarkdownApp) == nil)
    }

    @Test func turningTheDefaultAppOffWithoutAPreviousAppExplainsFinder() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.restore() }
        let apps = FakeApps(current: nil)
        let settings = sandbox.settings(apps)
        await settings.setOpensMarkdownFiles(true)
        #expect(settings.opensMarkdownFiles)
        await settings.setOpensMarkdownFiles(false)
        #expect(apps.requests == [sandbox.app])
        #expect(settings.opensMarkdownFiles)
        #expect(settings.defaultAppNote == Settings.chooseInFinder)
        try FileManager.default.removeItem(at: sandbox.other)
        sandbox.defaults.set(sandbox.other.path, forKey: Settings.Key.previousMarkdownApp)
        await settings.setOpensMarkdownFiles(false)
        #expect(apps.requests == [sandbox.app])
        #expect(settings.defaultAppNote == Settings.chooseInFinder)
    }

    @Test func aRefusedDefaultAppChangeIsExplained() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.restore() }
        let apps = FakeApps(current: sandbox.other)
        apps.refuses = true
        let settings = sandbox.settings(apps)
        await settings.setOpensMarkdownFiles(true)
        #expect(!settings.opensMarkdownFiles)
        #expect(settings.defaultAppNote?.contains("The change was refused.") == true)
    }

    @Test func theSettingsWindowHasFourPanesAndStaysHidden() throws {
        let sandbox = try Sandbox()
        defer { sandbox.restore() }
        let controller = SettingsWindowController(settings: sandbox.settings()) {}
        let window = try #require(controller.window)
        #expect(!window.isVisible)
        let tabs = try #require(window.contentViewController as? NSTabViewController)
        #expect(tabs.tabStyle == .toolbar)
        #expect(tabs.tabViewItems.map(\.label) == ["Appearance", "Editing", "Files", "Terminal"])
        for pane in SettingsWindowController.Pane.allCases {
            controller.pane = pane
            #expect(window.title == pane.title)
            let size = try #require(tabs.tabViewItems[pane.rawValue].viewController?.view.fittingSize)
            #expect(size.width == SettingsWindowController.width)
            #expect(size.height > 40)
        }
        #expect(!window.isVisible)
    }

    @Test func themePreviewsFollowTheMode() throws {
        let previews = ThemePreviews()
        let lamp = try #require(Theme.named("lamp"))
        let light = try #require(previews.image(of: lamp, dark: false))
        let dark = try #require(previews.image(of: lamp, dark: true))
        #expect(previews.image(of: lamp, dark: false) === light)
        #expect(previews.cached(lamp, dark: true) === dark)
        #expect(previews.images(dark: true).count == Theme.all.count)
        let corner = { (image: NSImage) -> NSColor? in
            (image.representations.first as? NSBitmapImageRep)?.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB)
        }
        let lightCorner = try #require(corner(light))
        let darkCorner = try #require(corner(dark))
        #expect(lightCorner.brightnessComponent > darkCorner.brightnessComponent + 0.4)
    }

    private func openDocument() throws -> MarkdownDocument {
        let document = MarkdownDocument()
        try document.read(from: Data("# Title\n\nSome words.".utf8), ofType: MarkdownDocument.markdownType)
        document.makeWindowControllers()
        return document
    }
}
