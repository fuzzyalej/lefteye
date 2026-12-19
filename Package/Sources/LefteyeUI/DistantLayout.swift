import AppKit

extension PageTextView {
    static let laidOutReach = 20_000
    static let loadedBeforeForgetting = 400_000

    func noteLaidOut(_ viewport: NSTextRange?) {
        guard !canSettleHeight, !distantLayout.isForgetting, let range = offsets(of: viewport) else { return }
        distantLayout.laidOut.insert(integersIn: range)
        guard !distantLayout.isTooFar, distantCount(around: range) > 2 * Self.laidOutReach else { return }
        distantLayout.isTooFar = true
        Task { @MainActor [weak self] in
            guard let self, distantLayout.isTooFar else { return }
            forgetDistantLayout(onlyTracked: true)
        }
    }

    func forgetDistantLayoutBeforeEditing() {
        guard distantLayout.isTooFar else { return }
        forgetDistantLayout()
    }

    func forgetAllDistantLayout() {
        guard let length = page.storage.textStorage?.length else { return }
        distantLayout.laidOut = IndexSet(integersIn: 0..<length)
        forgetDistantLayout()
    }

    func forgetDistantLayout(onlyTracked: Bool = false) {
        distantLayout.isTooFar = false
        guard !canSettleHeight, !hasMarkedText(), let layoutManager = textLayoutManager, let text = page.storage.textStorage,
            let viewport = offsets(of: layoutManager.textViewportLayoutController.viewportRange)
        else { return }
        let kept = kept(around: viewport)
        var distant = distantLayout.laidOut
        if !onlyTracked { distant.insert(integersIn: kept.upperBound..<text.length) }
        distant.remove(integersIn: kept)
        guard !distant.isEmpty else { return }
        let anchor = viewport.lowerBound
        let top = blockTop(atLocation: anchor)
        distantLayout.isForgetting = true
        defer { distantLayout.isForgetting = false }
        for range in distant.rangeView { dropCachedText(in: NSRange(range)) }
        distantLayout.laidOut = IndexSet(integersIn: kept)
        layoutManager.textViewportLayoutController.layoutViewport()
        if let top { keep(top, ofBlockAt: anchor) }
    }

    func forgetLoaded(since start: Int) {
        guard let manager = textLayoutManager, let text = page.storage.textStorage else { return }
        distantLayout.loaded += text.length - start
        guard distantLayout.loaded >= Self.loadedBeforeForgetting,
            let viewport = offsets(of: manager.textViewportLayoutController.viewportRange)
        else { return }
        distantLayout.loaded = 0
        let end = kept(around: viewport).upperBound
        guard end < text.length else { return }
        dropCachedText(in: NSRange(end..<text.length))
    }

    func forgetLayoutAfterLoading() {
        distantLayout.loaded = 0
        forgetAllDistantLayout()
    }

    private func dropCachedText(in range: NSRange) {
        guard let text = page.storage.textStorage else { return }
        page.storage.performEditingTransaction {
            page.storage.processEditing(for: text, edited: .editedAttributes, range: range, changeInLength: 0, invalidatedRange: range)
        }
    }

    private func kept(around viewport: Range<Int>) -> Range<Int> {
        let length = page.storage.textStorage?.length ?? 0
        return max(0, viewport.lowerBound - Self.laidOutReach)..<min(length, viewport.upperBound + Self.laidOutReach)
    }

    private func distantCount(around viewport: Range<Int>) -> Int {
        let kept = kept(around: viewport)
        return distantLayout.laidOut.count - distantLayout.laidOut.count(in: kept)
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
    var laidOut = IndexSet()
    var isTooFar = false
    var loaded = 0
    var isForgetting = false
}
