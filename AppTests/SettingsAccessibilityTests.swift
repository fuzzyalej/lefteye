import AppKit
import LefteyeUI
import Testing

@MainActor
struct AccessibilityTree {
    struct Node {
        let role: String
        let label: String
        let title: String
        let valueDescription: String
    }

    static let controlRoles: Set<String> = ["AXButton", "AXCheckBox", "AXPopUpButton", "AXSlider", "AXRadioGroup", "AXRadioButton", "AXTextField"]

    static func actLikeVoiceOver() {
        let app = NSApplication.shared as NSObject
        _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: "AXEnhancedUserInterface")
    }

    static func nodes(in root: NSView, settle window: NSWindow) -> [Node] {
        var found: [Node] = []
        for round in 0..<15 {
            found = []
            walk(root, depth: 0, into: &found)
            if round >= 3, found.contains(where: { controlRoles.contains($0.role) }) { break }
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        return found
    }

    private static func call(_ object: Any, _ name: String) -> Any? {
        guard let object = object as? NSObject, object.responds(to: NSSelectorFromString(name)) else { return nil }
        return object.perform(NSSelectorFromString(name))?.takeUnretainedValue()
    }

    private static func walk(_ element: Any, depth: Int, into found: inout [Node]) {
        guard depth < 40 else { return }
        found.append(
            Node(
                role: call(element, "accessibilityRole") as? String ?? "", label: call(element, "accessibilityLabel") as? String ?? "",
                title: call(element, "accessibilityTitle") as? String ?? "",
                valueDescription: call(element, "accessibilityValueDescription") as? String ?? ""))
        for child in call(element, "accessibilityChildren") as? [Any] ?? [] { walk(child, depth: depth + 1, into: &found) }
    }
}

@MainActor @Suite(.serialized) struct SettingsAccessibilityTests {
    @Test func everyControlHasALabelAndTheTextSizeSliderHasAValue() throws {
        AccessibilityTree.actLikeVoiceOver()
        let sandbox = try Sandbox()
        defer { sandbox.restore() }
        let settings = sandbox.settings()
        let controller = SettingsWindowController(settings: settings) {}
        let window = try #require(controller.window)
        var controlCount = 0
        for pane in SettingsWindowController.Pane.allCases {
            controller.pane = pane
            let content = try #require(window.contentView)
            let nodes = AccessibilityTree.nodes(in: content, settle: window)
            let controls = nodes.filter { AccessibilityTree.controlRoles.contains($0.role) }
            #expect(!controls.isEmpty, "\(pane)")
            controlCount += controls.count
            for control in controls where control.label.isEmpty && control.title.isEmpty {
                Issue.record("\(pane): a \(control.role) has no label")
            }
            #expect(controls.allSatisfy { !$0.label.contains(", \($0.label.split(separator: ",").first ?? "")") }, "\(pane): doubled label")
        }
        #expect(controlCount >= 20)
        controller.pane = .appearance
        let root = try #require(window.contentView)
        let slider = { () throws -> AccessibilityTree.Node in
            try #require(AccessibilityTree.nodes(in: root, settle: window).first { $0.role == "AXSlider" })
        }
        let standard = try slider()
        #expect(standard.label == "Text size")
        #expect(standard.valueDescription == "100 percent")
        settings.textSize = try #require(TextSize(step: 4))
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        #expect(try slider().valueDescription == "130 percent")
        let themes = AccessibilityTree.nodes(in: root, settle: window).filter { $0.role == "AXButton" }.map(\.label)
        #expect(Set(Theme.all.map(\.name)).isSubset(of: Set(themes)))
        #expect(!window.isVisible)
        let toolbarLabels = controller.window?.toolbar?.items.map(\.label) ?? []
        #expect(toolbarLabels == SettingsWindowController.Pane.allCases.map(\.title))
    }
}
