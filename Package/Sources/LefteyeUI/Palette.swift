import AppKit
import LefteyeCore

@MainActor
final class Palette {
    struct CalloutColors {
        let title: NSColor
        let line: NSColor
        let fill: NSColor
        let text: NSColor
    }

    private let named: [ColorName: NSColor]
    private let callouts: [Callout: CalloutColors]

    init(_ colors: Theme.Appearances) {
        func color(_ value: @escaping @Sendable (Theme.Colors) -> ThemeColor) -> NSColor {
            NSColor(light: value(colors.light), dark: value(colors.dark))
        }
        named = Dictionary(uniqueKeysWithValues: ColorName.allCases.map { name in (name, color { $0[name] }) })
        callouts = Dictionary(
            uniqueKeysWithValues: Callout.allCases.map { kind in
                (
                    kind,
                    CalloutColors(
                        title: color { $0[kind].title }, line: color { $0[kind].line }, fill: color { $0[kind].fill },
                        text: color { $0[kind].text })
                )
            })
    }

    subscript(name: ColorName) -> NSColor { named[name]! }
    subscript(callout: Callout) -> CalloutColors { callouts[callout]! }
}

extension NSColor {
    convenience init(light: ThemeColor, dark: ThemeColor) {
        self.init(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(isDark ? dark : light)
        }
    }

    convenience init(_ color: ThemeColor) {
        self.init(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)
    }
}
