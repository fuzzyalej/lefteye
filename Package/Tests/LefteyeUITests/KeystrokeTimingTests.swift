import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["LEFTEYE_TIMING"] == "1", "Timing runs only on request"))
struct KeystrokeTimingTests {
    static func document(bytes: Int) -> String {
        let core = Fixture.core.filter { ["agent-plan.md", "nested-lists.md"].contains($0.lastPathComponent) }.map(Fixture.read)
        let piece = ([Fixture.searchMove] + core).joined(separator: "\n\n")
        var text = ""
        while text.utf8.count < bytes { text += piece + "\n\n" }
        return text
    }

    private var count: Int { Int(ProcessInfo.processInfo.environment["LEFTEYE_COUNT"] ?? "") ?? 60 }

    @Test(arguments: [100_000, 5_000_000]) func oneKeystroke(bytes: Int) async {
        let source = Self.document(bytes: bytes)
        _ = NSApplication.shared
        let model = PageModel(source: source)
        let controller = PageViewController(model: model, theme: .plain, baseURL: nil)
        let window = PageWindowController.makeWindow(for: controller)
        window.setContentSize(NSSize(width: controller.standardSize.width, height: 900))
        window.ignoresMouseEvents = true
        window.styleMask = [.borderless]
        window.setFrameOrigin(NSPoint(x: -40_000, y: -40_000))
        window.orderFrontRegardless()
        #expect(!NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "\(window.frame)")
        defer { window.close() }
        window.makeFirstResponder(controller.textView)
        window.displayIfNeeded()
        let view = controller.textView
        view.undoManagerForEdits = UndoManager()
        view.editing.reparseDelay = .seconds(3_600)
        let label = "\(source.utf8.count / 1_000) KB"
        let top = source.utf16.distance(from: source.startIndex, to: source.range(of: "Search runs on the same")!.lowerBound)

        report("\(label), top, fresh", measure(view, window, at: top))
        let end = model.blocks[model.blocks.count - 3].block.range.lowerBound + 1
        report("\(label), end, fresh", measure(view, window, at: end))
        let middle = model.blocks[model.blocks.count / 2].block.range.lowerBound + 1
        report("\(label), middle, fresh", measure(view, window, at: middle))
        view.select(source: top..<top)
        view.scrollRangeToVisible(view.selectedRange())
        window.displayIfNeeded()
        let clip = controller.scrollView.contentView
        var y: CGFloat = 0
        let start = DispatchTime.now().uptimeNanoseconds
        while y < view.frame.height - clip.bounds.height {
            y += clip.bounds.height
            clip.scroll(to: NSPoint(x: 0, y: y))
            controller.scrollView.reflectScrolledClipView(clip)
            window.displayIfNeeded()
        }
        say("TIMING \(label) scrolled to the end in \((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000) ms")
        report("\(label), end, after scrolling", measure(view, window, at: model.blocks[model.blocks.count - 3].block.range.lowerBound + 1))
        report("\(label), middle, after scrolling", measure(view, window, at: model.blocks[model.blocks.count / 2].block.range.lowerBound + 1))
        clip.scroll(to: .zero)
        controller.scrollView.reflectScrolledClipView(clip)
        window.displayIfNeeded()
        report("\(label), top, after scrolling", measure(view, window, at: top + 3))
        await view.reparseNow()
        window.displayIfNeeded()
        report("\(label), top, after reparse", measure(view, window, at: top + 5))
    }

    private func measure(_ view: PageTextView, _ window: NSWindow, at offset: Int) -> [Double] {
        view.select(source: offset..<offset)
        view.activateAtCaret()
        view.scrollRangeToVisible(view.selectedRange())
        window.displayIfNeeded()
        var times: [Double] = []
        for index in 0..<count {
            let start = DispatchTime.now().uptimeNanoseconds
            view.insertText(index % 5 == 4 ? " " : "x", replacementRange: NSRange(location: NSNotFound, length: 0))
            window.displayIfNeeded()
            times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }
        return times
    }

    private func say(_ line: String) {
        FileHandle.standardError.write(Data((line + "\n").utf8))
    }

    private func report(_ label: String, _ times: [Double]) {
        let sorted = times.sorted()
        let median = sorted[sorted.count / 2]
        say("TIMING \(label): median \(String(format: "%.2f", median)) ms, worst \(String(format: "%.2f", sorted.last!)) ms, first \(String(format: "%.2f", times[0])) ms")
    }
}
