// Integration regression for the suggestion chip hit path. Requires macOS and
// the local artt engine on 127.0.0.1:8081. Compile with the app sources except
// main.swift, then run the resulting executable. A synthetic mouse click must
// change the actual NSTextView content, not merely select the suggestion card.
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
struct MacOSClickIntegration {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AppDelegate()
        app.delegate = delegate
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        let window: NSWindow = member(delegate, "window", as: NSWindow.self)
        let textView: NSTextView = member(delegate, "textView", as: NSTextView.self)
        textView.string = "Voçe chegou."
        delegate.perform(Selector(("checkText")))
        let deadline = Date().addingTimeInterval(15)
        var candidate: NSButton?
        while candidate == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            window.displayIfNeeded()
            candidate = descendants(window.contentView!).compactMap { $0 as? NSButton }.first { $0.title == "Você" }
        }
        guard let button = candidate else {
            print("FAIL: suggestion button unavailable")
            exit(1)
        }
        app.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let point = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        let hit = window.contentView!.hitTest(point)
        print("button hit=\(String(describing: type(of: hit!)))")
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil,
                                                 eventNumber: 1, clickCount: 1, pressure: 1) else { fatalError() }
            window.sendEvent(event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        print("after click=\(textView.string)")
        guard textView.string == "Você chegou." else { exit(1) }

        // A real Portuguese comma rule must travel through the same button path.
        textView.string = "Acho que sim mas não tenho certeza."
        delegate.perform(Selector(("checkText")))
        let punctuationDeadline = Date().addingTimeInterval(15)
        var punctuation: NSButton?
        while punctuation == nil && Date() < punctuationDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            window.displayIfNeeded()
            punctuation = descendants(window.contentView!).compactMap { $0 as? NSButton }.first { $0.title == "sim, mas" }
        }
        guard let commaButton = punctuation else {
            print("FAIL: punctuation button unavailable")
            exit(1)
        }
        let commaPoint = commaButton.convert(NSPoint(x: commaButton.bounds.midX, y: commaButton.bounds.midY), to: nil)
        guard window.contentView!.hitTest(commaPoint) === commaButton else {
            print("FAIL: punctuation button did not receive hit")
            exit(1)
        }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: commaPoint,
                                                 modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil,
                                                 eventNumber: 2, clickCount: 1, pressure: 1) else { fatalError() }
            window.sendEvent(event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        print("after punctuation click=\(textView.string)")
        guard textView.string == "Acho que sim, mas não tenho certeza." else { exit(1) }

        textView.string = "Olá tudo bem"
        delegate.perform(Selector(("checkText")))
        let greetingDeadline = Date().addingTimeInterval(15)
        var greeting: NSButton?
        while greeting == nil && Date() < greetingDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            window.displayIfNeeded()
            greeting = descendants(window.contentView!).compactMap { $0 as? NSButton }
                .first { $0.title == "Olá, tudo bem?" || $0.title == "Olá," }
        }
        guard let greetingButton = greeting else {
            print("FAIL: greeting button unavailable")
            exit(1)
        }
        let greetingPoint = greetingButton.convert(NSPoint(x: greetingButton.bounds.midX, y: greetingButton.bounds.midY), to: nil)
        guard window.contentView!.hitTest(greetingPoint) === greetingButton else {
            print("FAIL: greeting button did not receive hit")
            exit(1)
        }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: greetingPoint,
                                                 modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil,
                                                 eventNumber: 3, clickCount: 1, pressure: 1) else { fatalError() }
            window.sendEvent(event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        print("after greeting click=\(textView.string)")
        let expectedGreeting = greetingButton.title == "Olá," ? "Olá, tudo bem" : "Olá, tudo bem?"
        guard textView.string == expectedGreeting else { exit(1) }

        // Simulate typing in the editor without invoking "Revisar" manually.
        window.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: 0, length: textView.string.utf16.count))
        textView.insertText("Acho que sim mas não tenho certeza.", replacementRange: textView.selectedRange())
        let automaticDeadline = Date().addingTimeInterval(15)
        var automatic: NSButton?
        while automatic == nil && Date() < automaticDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            window.displayIfNeeded()
            automatic = descendants(window.contentView!).compactMap { $0 as? NSButton }.first { $0.title == "sim, mas" }
        }
        guard automatic != nil else {
            print("FAIL: automatic debounce did not show punctuation suggestion")
            exit(1)
        }
        print("automatic punctuation suggestion visible")

        window.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: 0, length: textView.string.utf16.count))
        textView.insertText("Você chegou a testar a escrita", replacementRange: textView.selectedRange())
        let finalStopDeadline = Date().addingTimeInterval(15)
        var finalStop: NSButton?
        while finalStop == nil && Date() < finalStopDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            window.displayIfNeeded()
            finalStop = descendants(window.contentView!).compactMap { $0 as? NSButton }
                .first { $0.title == "escrita?" || $0.title == "?" }
        }
        guard let questionButton = finalStop else {
            print("FAIL: automatic final-stop suggestion unavailable")
            exit(1)
        }
        let questionPoint = questionButton.convert(NSPoint(x: questionButton.bounds.midX, y: questionButton.bounds.midY), to: nil)
        guard window.contentView!.hitTest(questionPoint) === questionButton else {
            print("FAIL: final-stop button did not receive hit")
            exit(1)
        }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: questionPoint,
                                                 modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil,
                                                 eventNumber: 4, clickCount: 1, pressure: 1) else { fatalError() }
            window.sendEvent(event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        print("after final-stop click=\(textView.string)")
        guard textView.string == "Você chegou a testar a escrita?" else { exit(1) }
        guard textView.undoManager?.canUndo == true else {
            print("FAIL: final-stop correction cannot be undone")
            exit(1)
        }
        textView.undoManager?.undo()
        print("after final-stop undo=\(textView.string)")
        guard textView.string == "Você chegou a testar a escrita" else { exit(1) }
        exit(0)
    }
}
