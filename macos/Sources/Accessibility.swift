import Cocoa
import ApplicationServices
import Carbon

enum CaptureError: LocalizedError {
    case permission, noApp, blockedApp, unsafeField, unavailable, selection, tooLong, changed, cannotWrite, refused
    var errorDescription: String? {
        switch self {
        case .permission: return "Ative artt Corretor em Ajustes do Sistema → Privacidade e Segurança → Acessibilidade."
        case .noApp: return "Volte ao aplicativo de origem, selecione um texto e use Control + Option + R."
        case .blockedApp: return "Gerenciadores de senhas ficam fora da captura. Cole no revisor apenas o texto que você queira revisar."
        case .unsafeField: return "Este campo é protegido, não editável ou não expõe texto compatível. Use o revisor por copiar e colar."
        case .unavailable: return "O aplicativo não disponibiliza esta seleção por Acessibilidade. Copie e cole o texto no revisor."
        case .selection: return "Selecione o trecho a revisar e pressione Control + Option + R."
        case .tooLong: return "Selecione um trecho com até 20.000 caracteres UTF-16."
        case .changed: return "O campo, a seleção ou o conteúdo original mudou. Nada foi aplicado. Capture novamente ou copie o texto revisado."
        case .cannotWrite: return "O aplicativo não permite substituir a seleção por Acessibilidade. Use Copiar texto revisado e cole manualmente."
        case .refused: return "O aplicativo de origem recusou a alteração. Copie o texto revisado e cole manualmente."
        }
    }
}

struct TextSnapshot {
    let app: NSRunningApplication
    let element: AXUIElement
    let window: AXUIElement?
    let range: CFRange
    let selected: String
    let fullValue: String?
    var appName: String { app.localizedName ?? "Aplicativo" }
}

struct ObservedField {
    let app: NSRunningApplication
    let element: AXUIElement
    let text: String
}

enum ApplyOutcome {
    case verified, acceptedUnverified
}

final class AccessibilityBridge {
    private let queue = DispatchQueue(label: "com.artt.corretor.accessibility", qos: .userInitiated)
    // Password managers, the system's own credential windows and code generators are never read.
    private let alwaysDeniedBundleFragments = [
        "1password", "bitwarden", "lastpass", "keepass", "dashlane", "enpass", "keepersecurity", "callpod",
        "nordpass", "proton.pass", "strongbox", "roboform", "com.apple.passwords", "keychain",
        "securityagent", "loginwindow", "localauthentication", "authenticator", "authy"
    ]
    private static let privateHints = ["password", "senha", "passphrase", "passcode", "secret", "segredo", "cvv", "cvc",
        "security code", "código de segurança", "codigo de seguranca", "verification code", "código de verificação",
        "codigo de verificacao", "one-time", "token", "api key", "chave de api", "card number", "cartão", "cartao", "cpf", "cnpj"]
    // Short hints count only as whole words, so "opinião" or "shopping" do not look like "pin".
    private static let privateWords = try! NSRegularExpression(pattern: "\\b(pin|otp|totp|2fa|mfa)\\b")
    private let automaticDeniedBundleFragments = [
        "com.apple.terminal", "iterm", "warp", "ghostty", "alacritty", "wezterm", "kitty", "hyper",
        "com.apple.dt.xcode", "com.microsoft.vscode", "vscodium", "cursor", "sublimetext", "jetbrains",
        "zed", "nova", "textmate", "bbedit"
    ]

    var isTrusted: Bool { AXIsProcessTrusted() }

    func requestPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        openPermissionSettings()
    }

    func openPermissionSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }

    private func string(_ element: AXUIElement, _ attribute: String) -> String? {
        value(element, attribute) as? String
    }

    private func element(_ object: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = value(object, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private func range(_ element: AXUIElement) -> CFRange? {
        guard let value = value(element, kAXSelectedTextRangeAttribute),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange(location: 0, length: 0)
        guard AXValueGetValue(value as! AXValue, .cfRange, &range),
              range.location >= 0, range.length >= 0 else { return nil }
        return range
    }

    private func safeApp(monitoring: Bool = false) throws -> NSRunningApplication {
        guard isTrusted else { throw CaptureError.permission }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              !app.isTerminated else { throw CaptureError.noApp }
        let bundle = app.bundleIdentifier?.lowercased() ?? ""
        guard !bundle.isEmpty, !alwaysDeniedBundleFragments.contains(where: { bundle.contains($0) }),
              !monitoring || !automaticDeniedBundleFragments.contains(where: { bundle.contains($0) }) else {
            throw CaptureError.blockedApp
        }
        return app
    }

    private func focused(in app: NSRunningApplication) -> AXUIElement? {
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.35)
        guard let focused = element(application, kAXFocusedUIElementAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(focused, 0.35)
        return focused
    }

    private func safeField(_ field: AXUIElement, editable: Bool) -> Bool {
        let role = string(field, kAXRoleAttribute) ?? ""
        let subrole = string(field, kAXSubroleAttribute) ?? ""
        guard [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role),
              subrole != kAXSecureTextFieldSubrole,
              !(value(field, "AXProtectedContent") as? Bool ?? false) else { return false }
        let hints = [string(field, kAXTitleAttribute), string(field, kAXDescriptionAttribute),
                     string(field, kAXHelpAttribute), string(field, "AXPlaceholderValue")]
            .compactMap { $0 }.joined(separator: " ").lowercased()
        guard !Self.privateHints.contains(where: { hints.contains($0) }),
              Self.privateWords.firstMatch(in: hints, range: NSRange(location: 0, length: hints.utf16.count)) == nil else { return false }
        if editable {
            var settable = DarwinBoolean(false)
            let settableValue = AXUIElementIsAttributeSettable(field, kAXValueAttribute as CFString, &settable) == .success && settable.boolValue
            let markedEditable = value(field, "AXEditable") as? Bool ?? false
            guard settableValue || markedEditable else { return false }
        }
        return true
    }

    func captureSelection(completion: @escaping (Result<TextSnapshot, Error>) -> Void) {
        let app: NSRunningApplication
        do { app = try safeApp() }
        catch { completion(.failure(error)); return }
        queue.async {
            let result = Result { try self.captureSelection(in: app) }
            DispatchQueue.main.async {
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
                    completion(.failure(CaptureError.changed)); return
                }
                completion(result)
            }
        }
    }

    private func captureSelection(in app: NSRunningApplication) throws -> TextSnapshot {
        guard let field = focused(in: app) else { throw CaptureError.unavailable }
        guard safeField(field, editable: false) else { throw CaptureError.unsafeField }
        guard let selected = string(field, kAXSelectedTextAttribute), !selected.isEmpty,
              let selectedRange = range(field), selectedRange.length > 0 else { throw CaptureError.selection }
        guard selected.utf16.count <= 20_000 else { throw CaptureError.tooLong }
        guard selectedRange.length == selected.utf16.count else { throw CaptureError.unavailable }
        let full = string(field, kAXValueAttribute)
        if let full = full {
            let ns = full as NSString
            guard full.utf16.count <= 200_000,
                  selectedRange.location <= ns.length,
                  selectedRange.length <= ns.length - selectedRange.location,
                  Range(NSRange(location: selectedRange.location, length: selectedRange.length), in: full) != nil,
                  ns.substring(with: NSRange(location: selectedRange.location, length: selectedRange.length)) == selected else {
                throw CaptureError.unavailable
            }
        }
        guard let finalRange = range(field), finalRange.location == selectedRange.location,
              finalRange.length == selectedRange.length,
              string(field, kAXSelectedTextAttribute) == selected else { throw CaptureError.changed }
        return TextSnapshot(app: app, element: field, window: element(field, kAXWindowAttribute),
                            range: selectedRange, selected: selected, fullValue: full)
    }

    // Monitoring is deliberately stricter than manual selection. An unknown rich-text
    // status on AXTextArea is rejected; editable AXTextField is a plain-text control.
    func observePlainField(completion: @escaping (Result<ObservedField, Error>) -> Void) {
        let app: NSRunningApplication
        do { app = try safeApp(monitoring: true) }
        catch { completion(.failure(error)); return }
        queue.async {
            let result = Result { try self.observePlainField(in: app) }
            DispatchQueue.main.async {
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
                    completion(.failure(CaptureError.changed)); return
                }
                completion(result)
            }
        }
    }

    private func observePlainField(in app: NSRunningApplication) throws -> ObservedField {
        guard let field = focused(in: app), safeField(field, editable: true) else { throw CaptureError.unsafeField }
        let role = string(field, kAXRoleAttribute)
        let rich = (value(field, "AXRichText") as? Bool) ?? (value(field, "AXIsRichText") as? Bool)
        guard role == kAXTextFieldRole || (role == kAXTextAreaRole && rich == false) else { throw CaptureError.unsafeField }
        guard let text = string(field, kAXValueAttribute), !text.isEmpty else { throw CaptureError.unavailable }
        guard text.utf16.count <= 20_000 else { throw CaptureError.tooLong }
        return ObservedField(app: app, element: field, text: text)
    }

    func same(_ lhs: AXUIElement, _ rhs: AXUIElement) -> Bool { CFEqual(lhs, rhs) }

    func apply(_ reviewed: String, to snapshot: TextSnapshot, completion: @escaping (Result<ApplyOutcome, Error>) -> Void) {
        guard isTrusted else { completion(.failure(CaptureError.permission)); return }
        guard reviewed.utf16.count <= 20_000 else { completion(.failure(CaptureError.tooLong)); return }
        guard !snapshot.app.isTerminated,
              NSRunningApplication(processIdentifier: snapshot.app.processIdentifier)?.bundleIdentifier == snapshot.app.bundleIdentifier else {
            completion(.failure(CaptureError.changed)); return
        }
        // A click explicitly authorizes this single replacement. No synthesized
        // keyboard event, clipboard read, or whole-field AXValue write is used.
        guard snapshot.app.activate(options: [.activateIgnoringOtherApps]) else {
            completion(.failure(CaptureError.changed)); return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self = self else { return }
            self.queue.async {
            let finish: (Result<ApplyOutcome, Error>) -> Void = { result in
                DispatchQueue.main.async { completion(result) }
            }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == snapshot.app.processIdentifier,
                  let current = self.focused(in: snapshot.app), self.same(current, snapshot.element),
                  self.safeField(current, editable: false),
                  let currentRange = self.range(current),
                  currentRange.location == snapshot.range.location, currentRange.length == snapshot.range.length,
                  self.string(current, kAXSelectedTextAttribute) == snapshot.selected else {
                finish(.failure(CaptureError.changed)); return
            }
            if let originalWindow = snapshot.window {
                guard let currentWindow = self.element(current, kAXWindowAttribute), self.same(currentWindow, originalWindow) else {
                    finish(.failure(CaptureError.changed)); return
                }
            }
            if let full = snapshot.fullValue, self.string(current, kAXValueAttribute) != full {
                finish(.failure(CaptureError.changed)); return
            }
            var settable = DarwinBoolean(false)
            guard AXUIElementIsAttributeSettable(current, kAXSelectedTextAttribute as CFString, &settable) == .success,
                  settable.boolValue else { finish(.failure(CaptureError.cannotWrite)); return }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == snapshot.app.processIdentifier else {
                finish(.failure(CaptureError.changed)); return
            }
            // The settable query is another RPC and can take time. Revalidate once
            // more immediately before writing; AX does not provide transactions.
            guard let finalFocus = self.focused(in: snapshot.app), self.same(finalFocus, current),
                  snapshot.fullValue == nil || self.string(current, kAXValueAttribute) == snapshot.fullValue,
                  self.string(current, kAXSelectedTextAttribute) == snapshot.selected,
                  let finalRange = self.range(current), finalRange.location == snapshot.range.location,
                  finalRange.length == snapshot.range.length else {
                finish(.failure(CaptureError.changed)); return
            }
            guard AXUIElementSetAttributeValue(current, kAXSelectedTextAttribute as CFString, reviewed as CFString) == .success else {
                finish(.failure(CaptureError.refused)); return
            }
            if let original = snapshot.fullValue {
                let expected = (original as NSString).replacingCharacters(in: NSRange(location: snapshot.range.location, length: snapshot.range.length), with: reviewed)
                if self.string(current, kAXValueAttribute) == expected { finish(.success(.verified)); return }
            }
            if self.string(current, kAXSelectedTextAttribute) == reviewed { finish(.success(.verified)); return }
            // Some apps collapse the selection or update asynchronously. Never retry
            // a successful setter automatically: a second write could duplicate text.
            finish(.success(.acceptedUnverified))
            }
        }
    }
}

private let arttHotKeyHandler: EventHandlerUPP = { _, _, context in
    guard let context = context else { return OSStatus(eventNotHandledErr) }
    let owner = Unmanaged<GlobalHotKey>.fromOpaque(context).takeUnretainedValue()
    DispatchQueue.main.async { owner.callback() }
    return noErr
}

final class GlobalHotKey {
    let callback: () -> Void
    private var hotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    init(callback: @escaping () -> Void) { self.callback = callback }

    func register() -> Bool {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        guard InstallEventHandler(GetApplicationEventTarget(), arttHotKeyHandler, 1, &type, pointer, &eventHandler) == noErr else { return false }
        let identifier = EventHotKeyID(signature: 0x41525454, id: 1) // ARTT
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_R), UInt32(controlKey | optionKey), identifier,
                                         GetApplicationEventTarget(), 0, &hotKey)
        if status != noErr, let handler = eventHandler { RemoveEventHandler(handler); eventHandler = nil }
        return status == noErr
    }

    deinit {
        if let key = hotKey { UnregisterEventHotKey(key) }
        if let handler = eventHandler { RemoveEventHandler(handler) }
    }
}
