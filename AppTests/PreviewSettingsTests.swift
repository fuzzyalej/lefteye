import AppKit
import LefteyeUI
import Testing

@MainActor @Suite struct PreviewSettingsTests {
    @Test func thePreviewReadsTheThemeTheAppSaves() throws {
        let sandbox = try Sandbox()
        defer { sandbox.restore() }
        #expect(PreviewSettings(defaults: sandbox.defaults).theme.id == Theme.plain.id)
        let settings = sandbox.settings()
        for theme in Theme.all {
            settings.theme = theme
            #expect(PreviewSettings(defaults: sandbox.defaults).theme.id == theme.id)
        }
    }

    @Test func anUnknownOrUnreadableThemeFallsBackToPlain() throws {
        let sandbox = try Sandbox()
        defer { sandbox.restore() }
        sandbox.defaults.set("no-such-theme", forKey: PreviewSettings.themeKey)
        #expect(PreviewSettings(defaults: sandbox.defaults).theme.id == Theme.plain.id)
        #expect(PreviewSettings(defaults: nil).theme.id == Theme.plain.id)
    }

    @Test func thePreviewReadsTheSettingsOfTheAppThatHoldsIt() {
        #expect(PreviewSettings.appIdentifier(of: "com.lefteye.Lefteye.QuickLook") == "com.lefteye.Lefteye")
        #expect(PreviewSettings.appIdentifier(of: "com.lefteye.Lefteye.cli-test.QuickLook") == "com.lefteye.Lefteye.cli-test")
    }
}
