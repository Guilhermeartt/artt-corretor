// Compile with -D ARTT_TEST and the app sources except main.swift. This test
// injects LanguageTool-shaped matches and clicks the real AppKit suggestion
// chips, including zero-length insertions and offsets after an emoji.
import Cocoa

private func member<T>(_ object: Any, _ name: String, as type: T.Type) -> T {
    guard let value = Mirror(reflecting: object).children.first(where: { $0.label == name })?.value as? T else {
        fatalError("Missing app member \(name)")
    }
    return value
}

private func descendants(_ view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap(descendants)
}

@main
struct ClickPunctuationIntegration {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AppDelegate()
        app.delegate = delegate
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        let window: NSWindow = member(delegate, "window", as: NSWindow.self)
        let textView: NSTextView = member(delegate, "textView", as: NSTextView.self)
        app.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)

        let cases: [(String, Int, Int, String, String)] = [
            ("Olá", 0, 0, "“", "“Olá"),
            ("🚀 Vamos", 2, 0, ":", "🚀: Vamos"),
            ("Olá", 3, 0, ".", "Olá."),
            ("Olá,,", 4, 1, "", "Olá,"),
            ("Oi;", 2, 1, ",", "Oi,"),
            ("🚀 Ola", 3, 3, "Olá", "🚀 Olá"),
        ]
        for (original, offset, length, replacement, expected) in cases {
            let rule = Rule(id: "ARTT_TEST_PUNCT", description: "Pontuação", issueType: "punctuation", category: nil)
            let issue = CheckIssue(message: "Teste de pontuação", shortMessage: nil,
                                   offset: offset, length: length,
                                   replacements: [Replacement(value: replacement)], rule: rule)
            delegate.loadIssuesForTesting([issue], text: original)
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            window.displayIfNeeded()
            let views = descendants(window.contentView!)
            let chipTitle = replacement.isEmpty ? "Remover trecho" : replacement
            guard let chip = views.compactMap({ $0 as? NSButton }).first(where: { $0.title == chipTitle }),
                  views.compactMap({ $0 as? NSTextField }).contains(where: { $0.stringValue == "PONTUAÇÃO" }) else {
                print("FAIL missing punctuation chip/category for \(original)")
                exit(1)
            }
            if length == 0 && !views.compactMap({ $0 as? NSTextField }).contains(where: { $0.stringValue == "Pontuação / inserção" }) {
                print("FAIL missing insertion label for \(original)")
                exit(1)
            }
            let point = chip.convert(NSPoint(x: chip.bounds.midX, y: chip.bounds.midY), to: nil)
            guard window.contentView!.hitTest(point) === chip else {
                print("FAIL chip hit test for \(original)")
                exit(1)
            }
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                     timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: window.windowNumber, context: nil,
                                                     eventNumber: 1, clickCount: 1, pressure: 1) else { fatalError() }
                window.sendEvent(event)
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            guard textView.string == expected else {
                print("FAIL after click \(original): got \(textView.string), expected \(expected)")
                exit(1)
            }
            guard textView.undoManager?.canUndo == true else {
                print("FAIL missing undo for \(original)")
                exit(1)
            }
            textView.undoManager?.undo()
            guard textView.string == original else {
                print("FAIL undo \(original): got \(textView.string)")
                exit(1)
            }
            print("PASS \(original) -> \(expected) -> undo")
        }
        exit(0)
    }
}
