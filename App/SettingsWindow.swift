import AppKit
import LefteyeUI
import SwiftUI

@MainActor
final class SettingsWindowController: NSWindowController {
    enum Pane: Int, CaseIterable {
        case appearance, editing, files, terminal

        var title: String {
            switch self {
            case .appearance: "Appearance"
            case .editing: "Editing"
            case .files: "Files"
            case .terminal: "Terminal"
            }
        }

        var symbol: String {
            switch self {
            case .appearance: "paintpalette"
            case .editing: "pencil"
            case .files: "doc"
            case .terminal: "terminal"
            }
        }
    }

    static let width: CGFloat = 600

    let settings: Settings
    let previews = ThemePreviews()
    private let tabs = SettingsTabs()

    init(settings: Settings, installTerminalCommand: @escaping @MainActor () -> Void) {
        self.settings = settings
        _ = previews.images(dark: NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .preference
        super.init(window: window)
        tabs.tabStyle = .toolbar
        tabs.canPropagateSelectedChildViewControllerTitle = false
        for pane in Pane.allCases {
            let view = PaneView(pane: pane, settings: settings, previews: previews, installTerminalCommand: installTerminalCommand)
            let hosting = NSHostingController(rootView: view)
            hosting.sizingOptions = [.preferredContentSize]
            hosting.title = pane.title
            let item = NSTabViewItem(viewController: hosting)
            item.label = pane.title
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
            tabs.addTabViewItem(item)
        }
        window.contentViewController = tabs
        window.title = Pane.appearance.title
        window.center()
        NotificationCenter.default.addObserver(
            self, selector: #selector(appDidBecomeActive), name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    var pane: Pane {
        get { Pane(rawValue: tabs.selectedTabViewItemIndex) ?? .appearance }
        set { tabs.selectedTabViewItemIndex = newValue.rawValue }
    }

    override func showWindow(_ sender: Any?) {
        settings.refreshDefaultApp()
        super.showWindow(sender)
    }

    @objc private func appDidBecomeActive(_ notification: Notification) {
        settings.refreshDefaultApp()
    }
}

private final class SettingsTabs: NSTabViewController {
    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        guard let window = view.window, let item = tabViewItem, let content = item.viewController?.view else { return }
        window.title = item.label
        let size = content.fittingSize
        let frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        let top = window.frame.maxY
        window.setFrame(NSRect(x: window.frame.minX, y: top - frame.height, width: frame.width, height: frame.height), display: true, animate: window.isVisible)
    }
}

private struct PaneView: View {
    let pane: SettingsWindowController.Pane
    @Bindable var settings: Settings
    let previews: ThemePreviews
    let installTerminalCommand: @MainActor () -> Void

    var body: some View {
        Form {
            switch pane {
            case .appearance: AppearancePane(settings: settings, previews: previews)
            case .editing: EditingPane(settings: settings)
            case .files: FilesPane(settings: settings)
            case .terminal: TerminalPane(installTerminalCommand: installTerminalCommand)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(width: SettingsWindowController.width)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct AppearancePane: View {
    @Bindable var settings: Settings
    let previews: ThemePreviews

    var body: some View {
        Section("Theme") {
            ThemeGrid(selection: $settings.theme, previews: previews)
        }
        Section {
            Picker("Light or dark", selection: $settings.appearance) {
                Text("Match the Mac").tag(AppearanceChoice.matchMac)
                Text("Light").tag(AppearanceChoice.light)
                Text("Dark").tag(AppearanceChoice.dark)
            }
            .accessibilityLabel("Light or dark")
            LabeledContent("Text size") {
                Slider(value: textStep, in: 0...Double(TextSize.all.count - 1), step: 1) {
                    Text("Text size")
                } minimumValueLabel: {
                    Image(systemName: "textformat.size.smaller").accessibilityLabel("Smaller")
                } maximumValueLabel: {
                    Image(systemName: "textformat.size.larger").accessibilityLabel("Bigger")
                }
                .labelsHidden()
                .accessibilityValue(settings.textSize.spokenValue)
                .frame(maxWidth: 260)
            }
            Picker("Page width", selection: $settings.pageWidth) {
                Text("Narrow").tag(PageWidth.narrow)
                Text("Medium").tag(PageWidth.medium)
                Text("Wide").tag(PageWidth.wide)
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("Page width")
            Picker("Dim bright images in dark mode", selection: $settings.imageDimming) {
                Text("Never").tag(ImageDimming.never)
                Text("In Lamp").tag(ImageDimming.inLamp)
                Text("In all themes").tag(ImageDimming.inAllThemes)
            }
            .accessibilityLabel("Dim bright images in dark mode")
            Toggle("Wrap long code lines", isOn: $settings.wrapsCode)
                .accessibilityLabel("Wrap long code lines")
        }
    }

    private var textStep: Binding<Double> {
        Binding(
            get: { Double(settings.textSize.step) },
            set: { settings.textSize = TextSize(step: Int($0.rounded())) ?? .medium })
    }
}

extension TextSize {
    var spokenValue: String { "\(Int((scale * 100).rounded())) percent" }
}

private struct ThemeGrid: View {
    private static let columns = 4
    private static let spacing: CGFloat = 14
    private static let previewWidth: CGFloat = 120

    @Binding var selection: Theme
    let previews: ThemePreviews
    @Environment(\.colorScheme) private var colorScheme
    @State private var images: [String: NSImage] = [:]

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.previewWidth), spacing: Self.spacing), count: Self.columns), spacing: Self.spacing) {
            ForEach(Theme.all) { theme in
                Button {
                    selection = theme
                } label: {
                    ThemeTile(theme: theme, image: image(of: theme), isSelected: selection.id == theme.id)
                        .frame(width: Self.previewWidth)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(theme.name)
                .accessibilityAddTraits(selection.id == theme.id ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .task(id: colorScheme) {
            images = previews.images(dark: colorScheme == .dark)
        }
    }

    private func image(of theme: Theme) -> NSImage? {
        images[theme.id] ?? previews.cached(theme, dark: colorScheme == .dark)
    }
}

private struct ThemeTile: View {
    private static let corner: CGFloat = 6
    private static let ring: CGFloat = 3

    let theme: Theme
    let image: NSImage?
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let image {
                    Image(nsImage: image).resizable().aspectRatio(ThemePreview.size, contentMode: .fit)
                } else {
                    Color.secondary.opacity(0.1).aspectRatio(ThemePreview.size, contentMode: .fit)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Self.corner))
            .overlay {
                RoundedRectangle(cornerRadius: Self.corner).strokeBorder(.separator, lineWidth: 1)
            }
            .padding(Self.ring)
            .overlay {
                RoundedRectangle(cornerRadius: Self.corner + Self.ring)
                    .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: Self.ring)
            }
            Text(theme.name)
                .font(.callout)
                .foregroundStyle(isSelected ? .primary : .secondary)
        }
    }
}

@MainActor
final class ThemePreviews {
    private var images: [String: NSImage] = [:]

    func cached(_ theme: Theme, dark: Bool) -> NSImage? {
        images[key(theme, dark)]
    }

    func image(of theme: Theme, dark: Bool) -> NSImage? {
        if let image = cached(theme, dark: dark) { return image }
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) ?? NSAppearance.currentDrawing()
        let image = ThemePreview.image(of: theme, appearance: appearance)
        images[key(theme, dark)] = image
        return image
    }

    func images(dark: Bool) -> [String: NSImage] {
        var found: [String: NSImage] = [:]
        for theme in Theme.all { found[theme.id] = image(of: theme, dark: dark) }
        return found
    }

    private func key(_ theme: Theme, _ dark: Bool) -> String {
        "\(theme.id)-\(dark)"
    }
}

private struct EditingPane: View {
    @Bindable var settings: Settings

    var body: some View {
        Section {
            Toggle("Check spelling while typing", isOn: $settings.checksSpelling)
                .accessibilityLabel("Check spelling while typing")
            Toggle(isOn: $settings.usesSmartPunctuation) {
                Text("Smart quotes and dashes")
                Text("Changes text as you type it. Text that is already on the page stays as it is.")
            }
            .accessibilityLabel("Smart quotes and dashes")
        }
    }
}

private struct FilesPane: View {
    @Bindable var settings: Settings

    var body: some View {
        Section {
            Toggle(isOn: opensMarkdownFiles) {
                Text("Open markdown files with Lefteye by default")
                if let note = settings.defaultAppNote { Text(note) }
            }
            .accessibilityLabel("Open markdown files with Lefteye by default")
            Picker("Load images from the web", selection: $settings.webImages) {
                Text("On click").tag(WebImageLoading.onClick)
                Text("Always").tag(WebImageLoading.always)
            }
            .accessibilityLabel("Load images from the web")
            Picker("Reopen files from last time", selection: $settings.reopening) {
                Text("Match the Mac").tag(Reopening.matchMac)
                Text("Always").tag(Reopening.always)
                Text("Never").tag(Reopening.never)
            }
            .accessibilityLabel("Reopen files from last time")
        }
    }

    private var opensMarkdownFiles: Binding<Bool> {
        Binding(
            get: { settings.opensMarkdownFiles },
            set: { isOn in Task { await settings.setOpensMarkdownFiles(isOn) } })
    }
}

private struct TerminalPane: View {
    let installTerminalCommand: @MainActor () -> Void

    var body: some View {
        Section {
            LabeledContent {
                Button("Install…", action: installTerminalCommand)
                    .accessibilityLabel("Install the lefteye command")
            } label: {
                Text("Install the lefteye command")
                Text("Opens files from Terminal: type lefteye followed by a file name.")
            }
        }
    }
}
