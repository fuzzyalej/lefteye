import AppKit

@MainActor
struct TopAnchor {
    private let offset: Int
    private let lead: CGFloat
    private let share: CGFloat?
    private let laysOutEverything: Bool

    init?(at top: CGFloat, in layoutManager: NSTextLayoutManager, storage: NSTextContentStorage, laysOutEverything: Bool) {
        let width = layoutManager.textContainer?.size.width ?? 0
        let found: NSTextLayoutFragment?
        if laysOutEverything {
            layoutManager.ensureLayout(for: CGRect(x: 0, y: 0, width: width, height: top + 1))
            found = layoutManager.textLayoutFragment(for: CGPoint(x: width / 2, y: top))
        } else {
            found = Self.laidOutFragment(at: top, in: layoutManager)
        }
        guard let fragment = found else { return nil }
        let frame = fragment.layoutFragmentFrame
        let start = storage.offset(from: storage.documentRange.location, to: fragment.rangeInElement.location)
        self.laysOutEverything = laysOutEverything
        guard let line = fragment.textLineFragments.first(where: { frame.minY + $0.typographicBounds.maxY > top }) else {
            offset = start
            lead = top - frame.minY
            share = lead / max(1, frame.height)
            return
        }
        let bounds = line.typographicBounds.offsetBy(dx: 0, dy: frame.minY)
        offset = start + line.characterRange.location
        lead = top - bounds.minY
        share = lead < 0 ? nil : lead / max(1, bounds.height)
    }

    private init(offset: Int, lead: CGFloat, share: CGFloat?, laysOutEverything: Bool) {
        self.offset = offset
        self.lead = lead
        self.share = share
        self.laysOutEverything = laysOutEverything
    }

    func moved(to offset: Int) -> TopAnchor {
        TopAnchor(offset: offset, lead: lead, share: share, laysOutEverything: laysOutEverything)
    }

    private static func laidOutFragment(at top: CGFloat, in layoutManager: NSTextLayoutManager) -> NSTextLayoutFragment? {
        guard let viewport = layoutManager.textViewportLayoutController.viewportRange else { return nil }
        var found: NSTextLayoutFragment?
        layoutManager.enumerateTextLayoutFragments(from: viewport.location) { fragment in
            guard fragment.rangeInElement.location.compare(viewport.endLocation) == .orderedAscending else { return false }
            found = fragment
            return fragment.layoutFragmentFrame.maxY <= top
        }
        return found
    }

    var range: NSRange { NSRange(location: offset, length: 0) }

    func position(in layoutManager: NSTextLayoutManager, storage: NSTextContentStorage) -> CGFloat? {
        let documentStart = storage.documentRange.location
        guard let location = storage.location(documentStart, offsetBy: offset) else { return nil }
        if laysOutEverything {
            layoutManager.ensureLayout(for: NSTextRange(location: documentStart, end: location) ?? storage.documentRange)
        }
        guard let fragment = layoutManager.textLayoutFragment(for: location), laysOutEverything || fragment.state == .layoutAvailable else {
            return nil
        }
        let frame = fragment.layoutFragmentFrame
        let inner = offset - storage.offset(from: documentStart, to: fragment.rangeInElement.location)
        let lines = fragment.textLineFragments
        guard let line = lines.first(where: { NSLocationInRange(inner, $0.characterRange) }) ?? lines.last else {
            return frame.minY + (share ?? 0) * frame.height
        }
        let bounds = line.typographicBounds.offsetBy(dx: 0, dy: frame.minY)
        return bounds.minY + (share.map { $0 * bounds.height } ?? lead)
    }
}
