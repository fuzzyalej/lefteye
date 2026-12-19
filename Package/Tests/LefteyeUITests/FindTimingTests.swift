import AppKit
import LefteyeCore
import Testing

@testable import LefteyeUI

@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["LEFTEYE_TIMING"] == "1", "Timing runs only on request"))
struct FindTimingTests {
    private func milliseconds(since start: UInt64) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    @Test(arguments: [100_000, 5_000_000]) func incrementalSearch(bytes: Int) async {
        let source = KeystrokeTimingTests.document(bytes: bytes)
        let label = "\(source.utf8.count / 1_000) KB"
        let session = FindSession(source)
        defer { session.finish() }
        let finder = session.finder
        let textView = session.page.textView
        if !textView.canSettleHeight {
            textView.distantLayout.laidOut = 0..<session.page.storage.length
            textView.forgetDistantLayout()
        }

        var start = DispatchTime.now().uptimeNanoseconds
        _ = finder.string
        say("TIMING \(label) display find text built in \(milliseconds(since: start)) ms")

        let clock = ChangeClock()
        let observation = session.textFinder.observe(\.incrementalMatchRanges) { _, _ in
            MainActor.assumeIsolated { clock.changed = DispatchTime.now().uptimeNanoseconds }
        }
        defer { observation.invalidate() }
        guard let editor = session.page.open.window.firstResponder as? NSTextView else {
            Issue.record("No field editor")
            return
        }
        for query in ["Se", "Sea", "Sear", "Searc", "Search", "Search r", "**4", "**41", "zzqx"] {
            let before = session.textFinder.incrementalMatchRanges
            let selection = textView.selectedRange()
            clock.changed = 0
            start = DispatchTime.now().uptimeNanoseconds
            editor.selectAll(nil)
            editor.insertText(query, replacementRange: NSRange(location: NSNotFound, length: 0))
            let typing = milliseconds(since: start)
            await session.spin(5) { clock.changed != 0 && session.textFinder.incrementalMatchRanges != before }
            let shown = clock.changed == 0 ? -1 : Double(clock.changed - start) / 1_000_000
            await session.spin(5) { textView.selectedRange() != selection }
            let selected = textView.selectedRange() == selection ? -1 : milliseconds(since: start)
            say("TIMING \(label) \"\(query)\": keystroke \(typing) ms, matches counted after \(shown) ms, match selected after \(selected) ms, \(session.matchCount) matches, scope \(finder.scope)")
        }

        session.page.textView.editing.reparseDelay = .seconds(3_600)
        await session.search("index", replacing: true)
        let count = session.matchCount
        start = DispatchTime.now().uptimeNanoseconds
        await session.replaceAll(with: "catalog")
        say("TIMING \(label) replace all of \(count) matches in \(milliseconds(since: start) - 100) ms")
        #expect(!session.source.contains("index") || count == 0)
        start = DispatchTime.now().uptimeNanoseconds
        session.page.undo.undo()
        say("TIMING \(label) undo of the replace all in \(milliseconds(since: start)) ms")
        #expect(session.source == source)
    }
}

@MainActor
private final class ChangeClock {
    var changed: UInt64 = 0
}

private func say(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
}
