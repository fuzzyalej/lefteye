import AppKit
import LefteyeCore

extension PageTextView {
    func startLoading() {
        guard model.isLoading, editing.loading == nil else { return }
        editing.loading = Task { [weak self, model] in
            while await model.prepareNextPart() {
                guard let self, !Task.isCancelled else { return }
                if hasMarkedText() {
                    try? await Task.sleep(for: .milliseconds(100))
                    continue
                }
                autoreleasepool {
                    if let changes = model.appendNextPart(), !changes.isEmpty { showLoaded(changes) }
                }
                await Task.yield()
            }
            guard let self, !Task.isCancelled, !model.isLoading else { return }
            finishLoadingPage()
            if model.loadedLinkDefinitions { await reparseNow() }
            editing.loading = nil
        }
    }

    func completeLoading() {
        guard model.isLoading, !hasMarkedText() else { return }
        editing.loading?.cancel()
        editing.loading = nil
        let changes = model.loadRest()
        if let first = changes.first?.replaced.lowerBound {
            showLoaded([PageChange(replaced: first..<first, blocks: changes.flatMap(\.blocks))])
        }
        guard !model.isLoading else { return startLoading() }
        finishLoadingPage()
        if model.loadedLinkDefinitions { scheduleReparse(around: nil) }
    }

    func completeLoadingForSelection() {
        guard model.isLoading, let text = page.storage.textStorage else { return }
        let range = selectedRange()
        let reachesEnd = range.length > 0 && NSMaxRange(range) >= text.length
        completeLoading()
        if reachesEnd { setSelectedRange(NSRange(location: range.location, length: text.length - range.location)) }
    }

    private func finishLoadingPage() {
        page.refreshTablesAfterLoading()
        forgetLayoutAfterLoading()
        settleHeight()
    }

    func finishLoading() async {
        await editing.loading?.value
    }

    func close() {
        clearChangeMarks()
        stopRestyling()
        editing.loading?.cancel()
        editing.loading = nil
        editing.reparse?.cancel()
        model.pauseLoading()
        guard let manager = textLayoutManager else { return }
        page.storage.removeTextLayoutManager(manager)
    }

    func stopLoading() {
        editing.loading?.cancel()
        editing.loading = nil
        model.stopLoading()
    }

    private func showLoaded(_ changes: [PageChange]) {
        editing.syncDepth += 1
        defer { editing.syncDepth -= 1 }
        let selection = selectedRanges
        let start = page.storage.textStorage?.length ?? 0
        if changes.count == 1, page.appendLoaded(changes[0]) {
            forgetLoaded(since: start)
            redrawBackground()
            finder?.pageDidChange()
        } else {
            show(changes, around: nil)
        }
        if selectedRanges != selection { selectedRanges = selection }
    }
}

extension PageTextView {
    var viewportStorageRange: NSRange? {
        guard let viewport = textLayoutManager?.textViewportLayoutController.viewportRange else { return nil }
        let contents = page.storage
        let start = contents.offset(from: contents.documentRange.location, to: viewport.location)
        let end = contents.offset(from: contents.documentRange.location, to: viewport.endLocation)
        guard start != NSNotFound, end != NSNotFound else { return nil }
        return NSRange(location: start, length: max(0, end - start))
    }

    func startRestyling() {
        guard editing.restyling == nil else { return }
        editing.restyling = Task { [weak self] in
            await Task.yield()
            self?.forgetAllDistantLayout()
            while true {
                await Task.yield()
                guard let self, !Task.isCancelled else { return }
                if hasMarkedText() {
                    try? await Task.sleep(for: .milliseconds(100))
                    continue
                }
                guard restyleNextPart() else { break }
            }
            guard let self, !Task.isCancelled else { return }
            editing.restyling = nil
            forgetAllDistantLayout()
            settleHeight()
            redrawBackground()
        }
    }

    func finishRestyling() async {
        await editing.restyling?.value
    }

    func stopRestyling() {
        editing.restyling?.cancel()
        editing.restyling = nil
    }

    private func restyleNextPart() -> Bool {
        autoreleasepool {
            let more = keepingTopLine { page.restyleNextPart() }
            redrawBackground()
            return more
        }
    }

    func keepingTopLine<Result>(_ change: () -> Result) -> Result {
        guard let layoutManager = textLayoutManager, let scrollView = enclosingScrollView else { return change() }
        let clip = scrollView.contentView
        let top = clip.bounds.minY - textContainerOrigin.y
        guard top > 0, let anchor = TopAnchor(at: top, in: layoutManager, storage: page.storage, laysOutEverything: false) else { return change() }
        let result = change()
        scroll(toKeep: anchor)
        return result
    }

    func scroll(toKeep anchor: TopAnchor) {
        guard let layoutManager = textLayoutManager, let scrollView = enclosingScrollView else { return }
        let clip = scrollView.contentView
        let controller = layoutManager.textViewportLayoutController
        for _ in 0..<8 {
            controller.layoutViewport()
            guard let y = anchor.position(in: layoutManager, storage: page.storage) else {
                scrollRangeToVisible(anchor.range)
                continue
            }
            let target = (y + textContainerOrigin.y).rounded()
            guard abs(target - clip.bounds.minY) >= 0.5 else { break }
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: target))
            scrollView.reflectScrolledClipView(clip)
        }
    }
}
