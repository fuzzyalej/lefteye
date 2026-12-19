import AppKit

extension PageTextView {
    static let laidOutReach = 20_000

    func noteLaidOut(_ viewport: NSTextRange?) {
        guard !canSettleHeight, let range = offsets(of: viewport) else { return }
        let laidOut = distantLayout.laidOut.map { min($0.lowerBound, range.lowerBound)..<max($0.upperBound, range.upperBound) } ?? range
        distantLayout.laidOut = laidOut
        if !distantRanges(around: range, laidOut: laidOut, reach: 2 * Self.laidOutReach).isEmpty { distantLayout.isTooFar = true }
    }

    func forgetDistantLayoutBeforeEditing() {
        guard distantLayout.isTooFar else { return }
        forgetDistantLayout()
    }

    func forgetDistantLayout() {
        distantLayout.isTooFar = false
        guard !canSettleHeight, !hasMarkedText(), let layoutManager = textLayoutManager, let text = page.storage.textStorage,
            let laidOut = distantLayout.laidOut,
            let viewport = offsets(of: layoutManager.textViewportLayoutController.viewportRange)
        else { return }
        let distant = distantRanges(around: viewport, laidOut: laidOut, reach: Self.laidOutReach)
        guard !distant.isEmpty else { return }
        let anchor = viewport.lowerBound
        let top = blockTop(atLocation: anchor)
        page.storage.performEditingTransaction {
            for range in distant { text.edited(.editedAttributes, range: NSRange(range), changeInLength: 0) }
        }
        distantLayout.laidOut = max(0, viewport.lowerBound - Self.laidOutReach)..<min(text.length, viewport.upperBound + Self.laidOutReach)
        layoutManager.textViewportLayoutController.layoutViewport()
        if let top { keep(top, ofBlockAt: anchor) }
        distantLayout.isTooFar = false
    }

    private func distantRanges(around viewport: Range<Int>, laidOut: Range<Int>, reach: Int) -> [Range<Int>] {
        let length = page.storage.textStorage?.length ?? 0
        let keptStart = max(0, viewport.lowerBound - reach)
        let keptEnd = min(length, viewport.upperBound + reach)
        var ranges: [Range<Int>] = []
        if laidOut.lowerBound < keptStart { ranges.append(0..<keptStart) }
        if min(laidOut.upperBound, length) > keptEnd { ranges.append(keptEnd..<length) }
        return ranges
    }

    private func offsets(of range: NSTextRange?) -> Range<Int>? {
        guard let range else { return nil }
        let contents = page.storage
        let start = contents.offset(from: contents.documentRange.location, to: range.location)
        let end = contents.offset(from: contents.documentRange.location, to: range.endLocation)
        guard start != NSNotFound, end != NSNotFound else { return nil }
        return start..<max(start, end)
    }
}

struct DistantLayout {
    var laidOut: Range<Int>?
    var isTooFar = false
}
