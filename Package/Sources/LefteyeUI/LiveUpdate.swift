import AppKit
import LefteyeCore

enum FileUpdate: Equatable {
    case unchanged
    case inPlace
    case rebuilt
}

struct ChangeMarksState {
    var marks: [ChangeMark] = []
    var opacity: CGFloat = 1
    var holding: Task<Void, Never>?
    var fading: CADisplayLink?
    var fadeStart: CFTimeInterval = 0
}

extension PageTextView {
    static let fileChangedAnnouncement = "The file changed in another app."
    static let outsideChangeActionName = "Change from Another App"

    @discardableResult
    func showChangedFile(_ text: String) -> FileUpdate {
        let difference = SourceDifference(from: model.wholeSource, to: text)
        guard !difference.isEmpty else { return .unchanged }
        guard !model.isLoading, !difference.isRewrite else {
            replaceSource(with: text)
            clearChangeMarks()
            announce(Self.fileChangedAnnouncement)
            return .rebuilt
        }
        discardComposition()
        endTyping()
        let before = sourceSelection
        let after = movedSelection(before, by: difference)
        let cursor = keptCursor(by: difference)
        var inverse: [SourceEdit] = []
        keepingTopSource(difference.newOffset(forOld:)) {
            let result = commit(difference.edits, cursor: cursor)
            inverse = result.inverse
            show(result.changes, around: nil)
            select(source: after)
            settleHeight()
        }
        model.forgetChanges()
        register(UndoStep(edits: inverse, before: before, after: after, activates: false), named: Self.outsideChangeActionName)
        scheduleReparse(around: nil)
        showChangeMarks(difference.marks(in: model.blocks))
        announce(Self.fileChangedAnnouncement)
        return .inPlace
    }

    private func movedSelection(_ range: Range<Int>, by difference: SourceDifference) -> Range<Int> {
        let touched = [range.lowerBound, range.upperBound].compactMap { model.position(forSource: $0)?.block }.map { model.blocks[$0].block.range }
        let start = difference.newOffset(forOld: range.lowerBound)
        guard !touched.contains(where: difference.changes(old:)), !difference.changes(old: range) else { return start..<start }
        return start..<max(start, difference.newOffset(forOld: range.upperBound))
    }

    private func keptCursor(by difference: SourceDifference) -> Int? {
        guard let active = model.activeIndex, active < model.blocks.count, let cursor = model.cursor else { return nil }
        guard !difference.changes(old: model.blocks[active].block.range) else { return nil }
        return difference.newOffset(forOld: cursor)
    }

    func keepingTopSource(_ mapping: (Int) -> Int, _ change: () -> Void) {
        guard let layoutManager = textLayoutManager, let scrollView = enclosingScrollView else { return change() }
        let top = scrollView.contentView.bounds.minY - textContainerOrigin.y
        guard top > 0, let anchor = TopAnchor(at: top, in: layoutManager, storage: page.storage, laysOutEverything: canSettleHeight) else {
            return change()
        }
        let source = page.sourceOffset(at: anchor.range.location)
        change()
        scroll(toKeep: anchor.moved(to: page.location(ofSource: mapping(source))))
    }
}

extension PageTextView {
    func showChangeMarks(_ marks: [ChangeMark]) {
        clearChangeMarks()
        guard !marks.isEmpty else { return }
        changeMarks.marks = marks
        changeMarks.opacity = 1
        let hold = page.theme.changes.holdTime
        changeMarks.holding = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(hold))) != nil, let self else { return }
            startFadingChangeMarks()
        }
        setNeedsDisplay(changeMarkStrip)
    }

    func clearChangeMarks() {
        changeMarks.holding?.cancel()
        changeMarks.holding = nil
        changeMarks.fading?.invalidate()
        changeMarks.fading = nil
        guard !changeMarks.marks.isEmpty else { return }
        changeMarks.marks = []
        setNeedsDisplay(changeMarkStrip)
    }

    func startFadingChangeMarks() {
        guard !changeMarks.marks.isEmpty, changeMarks.fading == nil else { return }
        changeMarks.holding = nil
        changeMarks.fadeStart = CACurrentMediaTime()
        let link = displayLink(target: self, selector: #selector(fadeChangeMarks(_:)))
        link.add(to: .main, forMode: .common)
        changeMarks.fading = link
    }

    @objc private func fadeChangeMarks(_ link: CADisplayLink) {
        fadeChangeMarks(after: CACurrentMediaTime() - changeMarks.fadeStart)
    }

    func fadeChangeMarks(after elapsed: CFTimeInterval) {
        let fade = page.theme.changes.fadeTime
        changeMarks.opacity = fade > 0 ? max(0, 1 - CGFloat(elapsed / fade)) : 0
        guard changeMarks.opacity > 0 else { return clearChangeMarks() }
        setNeedsDisplay(changeMarkStrip)
    }

    var changeMarkStrip: NSRect {
        NSRect(x: visibleRect.minX, y: visibleRect.minY, width: max(0, page.margin - visibleRect.minX), height: visibleRect.height)
    }

    func drawChangeMarks(in rect: NSRect, _ context: CGContext) {
        guard !changeMarks.marks.isEmpty, changeMarks.opacity > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setAlpha(changeMarks.opacity)
        let style = page.theme.changes
        for mark in changeMarkFrames() where mark.frame.intersects(rect) {
            let color = page.color(mark.isRemoval ? .removalMark : .changeMark).cgColor
            context.setFillColor(color)
            if mark.isRemoval {
                context.fillEllipse(in: mark.frame)
            } else {
                context.addPath(CGPath(roundedRect: mark.frame, cornerWidth: style.barRadius, cornerHeight: style.barRadius, transform: nil))
                context.fillPath()
            }
        }
    }

    func changeMarkFrames() -> [(frame: CGRect, isRemoval: Bool)] {
        guard !changeMarks.marks.isEmpty, let length = page.storage.textStorage?.length else { return [] }
        let style = page.theme.changes
        let barLeft = page.margin - style.barOffset - style.barWidth
        let dotLeft = barLeft + (style.barWidth - style.removalSize) / 2
        let ranges = changeMarks.marks.map { mark -> (range: Range<Int>, isRemoval: Bool) in
            switch mark {
            case .changed(let range):
                let start = page.location(ofSource: range.lowerBound)
                return (start..<max(start, page.location(ofSource: range.upperBound)), false)
            case .removed(let offset):
                let location = page.location(ofSource: offset)
                return (location..<location, true)
            }
        }
        let origin = textContainerOrigin
        var frames: [(frame: CGRect, isRemoval: Bool)] = []
        var previousBottom: CGFloat?
        var lastBottom: CGFloat?
        eachVisibleFragment { fragment, location in
            let frame = fragment.layoutFragmentFrame.offsetBy(dx: origin.x, dy: origin.y)
            let lines = fragment.textLineFragments.map(\.typographicBounds)
            let top = frame.minY + (lines.first?.minY ?? 0)
            let bottom = frame.minY + (lines.last?.maxY ?? frame.height)
            let end = location + page.storage.offset(from: fragment.rangeInElement.location, to: fragment.rangeInElement.endLocation)
            for mark in ranges {
                if mark.isRemoval {
                    guard mark.range.lowerBound == location else { continue }
                    let center = ((previousBottom ?? frame.minY) + top) / 2
                    frames.append((CGRect(x: dotLeft, y: center - style.removalSize / 2, width: style.removalSize, height: style.removalSize), true))
                } else if mark.range.lowerBound < max(end, location + 1), location < max(mark.range.upperBound, mark.range.lowerBound + 1) {
                    frames.append((CGRect(x: barLeft, y: top, width: style.barWidth, height: max(0, bottom - top)), false))
                }
            }
            previousBottom = bottom
            lastBottom = bottom
        }
        if let lastBottom, ranges.contains(where: { $0.isRemoval && $0.range.lowerBound >= length }),
            viewportStorageRange.map({ NSMaxRange($0) >= length }) ?? false
        {
            frames.append((CGRect(x: dotLeft, y: lastBottom + style.removalSize / 2, width: style.removalSize, height: style.removalSize), true))
        }
        return frames
    }

    func postAnnouncement(_ text: String) {
        NSAccessibility.post(
            element: self, notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}
