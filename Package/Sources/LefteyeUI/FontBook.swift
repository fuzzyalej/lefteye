import AppKit

@MainActor
final class FontBook {
    struct Request: Hashable {
        let family: String
        let size: CGFloat
        let weight: Int
        var isItalic = false
        var slant: CGFloat = 0
        var hasTabularFigures = false
    }

    private let families: [String: FontFamily]
    private var fonts: [Request: NSFont] = [:]

    init(families: [String: FontFamily] = ThemeFile.standard.fonts) {
        self.families = families
    }

    func font(_ request: Request) -> NSFont {
        if let font = fonts[request] { return font }
        let font = makeFont(request)
        fonts[request] = font
        return font
    }

    private func makeFont(_ request: Request) -> NSFont {
        let family = families[request.family]
        var descriptor = family.flatMap { Self.descriptor(for: $0, request) } ?? NSFont.systemFont(ofSize: request.size).fontDescriptor
        if request.hasTabularFigures {
            let feature: [NSFontDescriptor.FeatureKey: Int] = [
                .typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector,
            ]
            descriptor = descriptor.addingAttributes([.featureSettings: [feature]])
        }
        if request.slant != 0 {
            let shear = tan(request.slant * .pi / 180)
            let matrix = AffineTransform(m11: request.size, m12: 0, m21: shear * request.size, m22: request.size, tX: 0, tY: 0)
            return NSFont(descriptor: descriptor, textTransform: matrix) ?? .systemFont(ofSize: request.size)
        }
        return NSFont(descriptor: descriptor, size: request.size) ?? .systemFont(ofSize: request.size)
    }

    private static func descriptor(for family: FontFamily, _ request: Request) -> NSFontDescriptor? {
        if let design = systemDesign(of: family) {
            let font = NSFont.systemFont(ofSize: request.size, weight: NSFont.Weight(css: request.weight))
            let descriptor = font.fontDescriptor.withDesign(design)
            guard request.isItalic, family.hasItalic else { return descriptor }
            return descriptor?.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.italic))
        }
        let names = family.native.components(separatedBy: ", ")
        let faces = names.compactMap { NSFont(name: $0, size: request.size)?.fontDescriptor }
        let matching = faces.filter { $0.symbolicTraits.contains(.italic) == (request.isItalic && family.hasItalic) }
        let target = NSFont.Weight(css: request.weight).rawValue
        return (matching.isEmpty ? faces : matching).min { abs(weight(of: $0) - target) < abs(weight(of: $1) - target) }
    }

    private static func systemDesign(of family: FontFamily) -> NSFontDescriptor.SystemDesign? {
        switch family.native {
        case "system font, serif design": .serif
        case "system font, default design": .default
        case "system font, monospaced design": .monospaced
        case "system font, rounded design": .rounded
        default: nil
        }
    }

    private static func weight(of descriptor: NSFontDescriptor) -> CGFloat {
        let traits = descriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
        return traits?[.weight] as? CGFloat ?? 0
    }
}

extension NSFont.Weight {
    init(css: Int) {
        switch css {
        case ..<350: self = .light
        case ..<450: self = .regular
        case ..<550: self = .medium
        case ..<650: self = .semibold
        default: self = .bold
        }
    }
}

extension NSFont {
    var roundedAscent: CGFloat { ascender.roundedToHalf() }
    var roundedDescent: CGFloat { (-descender).roundedToHalf() }

    func baseline(inLineOf height: CGFloat) -> CGFloat {
        ((height - roundedAscent - roundedDescent) / 2).roundedToHalf(.down) + roundedAscent
    }
}

extension CGFloat {
    func roundedToHalf(_ rule: FloatingPointRoundingRule = .toNearestOrAwayFromZero) -> CGFloat {
        (self * 2).rounded(rule) / 2
    }
}

extension CGContext {
    func snapped(_ y: CGFloat) -> CGFloat {
        let pixels = abs(convertToDeviceSpace(CGSize(width: 1, height: 1)).height)
        return pixels > 0 ? (y * pixels).rounded() / pixels : y
    }
}
