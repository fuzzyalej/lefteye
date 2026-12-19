import AppKit
import LefteyeUI
import Observation
import UniformTypeIdentifiers

enum AppearanceChoice: String, CaseIterable {
    case matchMac, light, dark

    var appearance: NSAppearance? {
        switch self {
        case .matchMac: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

enum WebImageLoading: String, CaseIterable {
    case onClick, always
}

enum Reopening: String, CaseIterable {
    case matchMac, always, never
}

@MainActor
protocol DefaultApps: AnyObject {
    func defaultApp(toOpen type: UTType) -> URL?
    func makeDefaultApp(_ app: URL, toOpen type: UTType) async throws
}

extension NSWorkspace: DefaultApps {
    func defaultApp(toOpen type: UTType) -> URL? {
        urlForApplication(toOpen: type)
    }

    func makeDefaultApp(_ app: URL, toOpen type: UTType) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            setDefaultApplication(at: app, toOpen: type) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }
}

@MainActor @Observable final class Settings {
    enum Key {
        static let theme = "theme"
        static let appearance = "appearance"
        static let textSize = "textSize"
        static let pageWidth = "pageWidth"
        static let imageDimming = "imageDimming"
        static let wrapsCode = "wrapsCode"
        static let checksSpelling = "checksSpelling"
        static let smartPunctuation = "smartPunctuation"
        static let webImages = "webImages"
        static let reopening = "reopening"
        static let previousMarkdownApp = "previousMarkdownApp"
        static let keepsWindows = "NSQuitAlwaysKeepsWindows"
    }

    static let markdownType = UTType(importedAs: MarkdownDocument.markdownType)
    static let chooseInFinder =
        "To open markdown files with another app, select a markdown file in Finder and choose File > Get Info. Under Open With, choose the app, then click Change All."

    var theme: Theme {
        didSet { save(theme.id, Key.theme) }
    }
    var appearance: AppearanceChoice {
        didSet {
            save(appearance.rawValue, Key.appearance)
            applyAppearance()
        }
    }
    var textSize: TextSize {
        didSet { save(textSize.step, Key.textSize) }
    }
    var pageWidth: PageWidth {
        didSet { save(pageWidth.rawValue, Key.pageWidth) }
    }
    var imageDimming: ImageDimming {
        didSet { save(imageDimming.rawValue, Key.imageDimming) }
    }
    var wrapsCode: Bool {
        didSet { save(wrapsCode, Key.wrapsCode) }
    }
    var checksSpelling: Bool {
        didSet { save(checksSpelling, Key.checksSpelling) }
    }
    var usesSmartPunctuation: Bool {
        didSet { save(usesSmartPunctuation, Key.smartPunctuation) }
    }
    var webImages: WebImageLoading {
        didSet { save(webImages.rawValue, Key.webImages) }
    }
    var reopening: Reopening {
        didSet {
            save(reopening.rawValue, Key.reopening)
            applyReopening()
        }
    }
    private(set) var opensMarkdownFiles = false
    private(set) var defaultAppNote: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let workspace: any DefaultApps
    @ObservationIgnored private let app: URL
    @ObservationIgnored private var isLoaded = false

    init(defaults: UserDefaults, workspace: any DefaultApps = NSWorkspace.shared, app: URL = Bundle.main.bundleURL) {
        self.defaults = defaults
        self.workspace = workspace
        self.app = app
        theme = defaults.string(forKey: Key.theme).flatMap(Theme.named) ?? .plain
        appearance = Self.choice(defaults, Key.appearance) ?? .matchMac
        textSize = (defaults.object(forKey: Key.textSize) as? Int).flatMap(TextSize.init(step:)) ?? .medium
        pageWidth = Self.choice(defaults, Key.pageWidth) ?? .medium
        imageDimming = Self.choice(defaults, Key.imageDimming) ?? .inLamp
        wrapsCode = defaults.object(forKey: Key.wrapsCode) as? Bool ?? true
        checksSpelling = defaults.object(forKey: Key.checksSpelling) as? Bool ?? true
        usesSmartPunctuation = defaults.object(forKey: Key.smartPunctuation) as? Bool ?? false
        webImages = Self.choice(defaults, Key.webImages) ?? .onClick
        reopening = Self.choice(defaults, Key.reopening) ?? .matchMac
        isLoaded = true
        applyAppearance()
        applyReopening()
        applyPages()
        refreshDefaultApp()
    }

    var pageOptions: PageOptions {
        var options = PageOptions()
        options.theme = theme
        options.textSize = textSize
        options.pageWidth = pageWidth
        options.imageDimming = imageDimming
        options.wrapsCode = wrapsCode
        options.loadsWebImages = webImages == .always
        options.checksSpelling = checksSpelling
        options.usesSmartPunctuation = usesSmartPunctuation
        return options
    }

    func refreshDefaultApp() {
        opensMarkdownFiles = isThisApp(workspace.defaultApp(toOpen: Self.markdownType))
    }

    func setOpensMarkdownFiles(_ isOn: Bool) async {
        defaultAppNote = nil
        let current = workspace.defaultApp(toOpen: Self.markdownType)
        if isOn, !isThisApp(current) {
            if let current { defaults.set(current.path, forKey: Key.previousMarkdownApp) }
            await makeDefault(app, failure: "Lefteye couldn’t become the default app for markdown files.")
        } else if !isOn, isThisApp(current) {
            if let previous = defaults.string(forKey: Key.previousMarkdownApp).map(URL.init(fileURLWithPath:)),
                FileManager.default.fileExists(atPath: previous.path), !isThisApp(previous)
            {
                await makeDefault(previous, failure: "Lefteye couldn’t give markdown files back to \(previous.deletingPathExtension().lastPathComponent).")
                if defaultAppNote == nil { defaults.removeObject(forKey: Key.previousMarkdownApp) }
            } else {
                defaultAppNote = Self.chooseInFinder
            }
        }
        refreshDefaultApp()
    }

    private func makeDefault(_ target: URL, failure: String) async {
        do {
            try await workspace.makeDefaultApp(target, toOpen: Self.markdownType)
        } catch {
            defaultAppNote = "\(failure) \(error.localizedDescription)"
        }
    }

    private func isThisApp(_ url: URL?) -> Bool {
        guard let url else { return false }
        if url.standardizedFileURL.resolvingSymlinksInPath() == app.standardizedFileURL.resolvingSymlinksInPath() { return true }
        guard let identifier = Bundle(url: url)?.bundleIdentifier else { return false }
        return identifier == Bundle(url: app)?.bundleIdentifier
    }

    private func save(_ value: Any, _ key: String) {
        guard isLoaded else { return }
        defaults.set(value, forKey: key)
        applyPages()
    }

    private func applyPages() {
        MarkdownDocument.pageOptions = pageOptions
    }

    private func applyAppearance() {
        NSApplication.shared.appearance = appearance.appearance
    }

    private func applyReopening() {
        switch reopening {
        case .matchMac: defaults.removeObject(forKey: Key.keepsWindows)
        case .always: defaults.set(true, forKey: Key.keepsWindows)
        case .never: defaults.set(false, forKey: Key.keepsWindows)
        }
    }

    private nonisolated static func choice<Choice: RawRepresentable>(_ defaults: UserDefaults, _ key: String) -> Choice? where Choice.RawValue == String {
        defaults.string(forKey: key).flatMap { Choice(rawValue: $0) }
    }
}
