// Integration regression: applying one suggestion keeps the other findings of
// the last scan on screen while the edited sentences are rechecked quietly.
// Requires macOS and the local artt engine on 127.0.0.1:8081. Compile with the
// app sources except main.swift, then run the resulting executable.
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
struct MacOSKeepSuggestionsIntegration {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AppDelegate()
        app.delegate = delegate
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        let window: NSWindow = member(delegate, "window", as: NSWindow.self)
        let textView: NSTextView = member(delegate, "textView", as: NSTextView.self)
        let badge: NSTextField = member(delegate, "countBadge", as: NSTextField.self)
        func button(_ title: String) -> NSButton? {
            descendants(window.contentView!).compactMap { $0 as? NSButton }.first { $0.title == title }
        }
        func card(of view: NSView) -> NSView? {
            var current = view.superview
            while let candidate = current, String(describing: type(of: candidate)) != "CardView" { current = candidate.superview }
            return current
        }
        textView.string = "Voçe chegou cedo. Ele tambem veio."
        delegate.perform(Selector(("checkText")))
        let deadline = Date().addingTimeInterval(15)
        while (button("Você") == nil || button("também") == nil) && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        guard let first = button("Você"), button("também") != nil else { print("FAIL: suggestions unavailable"); exit(1) }
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        let before = Int(badge.stringValue) ?? 0
        first.performClick(nil)
        // No run loop turn yet: the engine cannot have answered.
        guard textView.string == "Você chegou cedo. Ele tambem veio." else { print("FAIL: text=\(textView.string)"); exit(1) }
        guard let kept = button("também"), let keptCard = card(of: kept) else { print("FAIL: remaining suggestion vanished"); exit(1) }
        guard keptCard.alphaValue == 1 else { print("FAIL: remaining card was re-animated"); exit(1) }
        guard Int(badge.stringValue) == before - 1 else { print("FAIL: badge=\(badge.stringValue) before=\(before)"); exit(1) }
        print("kept after click: badge \(before) -> \(badge.stringValue)")
        RunLoop.main.run(until: Date().addingTimeInterval(4.0))
        guard button("também") === kept else { print("FAIL: cards rebuilt after identical background recheck"); exit(1) }
        kept.performClick(nil)
        guard textView.string == "Você chegou cedo. Ele também veio." else { print("FAIL: second text=\(textView.string)"); exit(1) }
        print("Keep suggestions: PASS")
        exit(0)
    }
}
