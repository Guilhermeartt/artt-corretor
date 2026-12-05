import Cocoa

/// Paleta artt: amarelo forte com tinta preta; fundos neutros que seguem o modo claro/escuro do Mac.
private enum Palette {
    static let yellow = NSColor(calibratedRed: 1.0, green: 0.835, blue: 0.0, alpha: 1)
    static let ink = NSColor(calibratedRed: 0.067, green: 0.067, blue: 0.063, alpha: 1)
    static func dynamic(_ name: String, light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: NSColor.Name(name)) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }
    static let background = dynamic("arttBackground",
        light: NSColor(calibratedRed: 0.965, green: 0.961, blue: 0.941, alpha: 1),
        dark: NSColor(calibratedRed: 0.047, green: 0.047, blue: 0.043, alpha: 1))
    static let surface = dynamic("arttSurface", light: .white,
        dark: NSColor(calibratedRed: 0.086, green: 0.086, blue: 0.078, alpha: 1))
    static let soft = dynamic("arttSoft",
        light: NSColor(calibratedRed: 1.0, green: 0.953, blue: 0.651, alpha: 1),
        dark: NSColor(calibratedRed: 0.227, green: 0.2, blue: 0.0, alpha: 1))
    static let line = dynamic("arttLine",
        light: NSColor(calibratedRed: 0.871, green: 0.863, blue: 0.816, alpha: 1),
        dark: NSColor(calibratedRed: 0.173, green: 0.173, blue: 0.157, alpha: 1))
}

/// Cartão de sugestão: superfície e contorno acompanham a aparência, com faixa amarela à esquerda.
private final class CardView: NSView {
    private let stripe = NSView()
    var issue: CheckIssue?
    convenience init(stripe: Bool) {
        self.init(frame: .zero)
        self.stripe.isHidden = !stripe
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        layer?.masksToBounds = true
        stripe.wantsLayer = true
        stripe.layer?.backgroundColor = Palette.yellow.cgColor
        stripe.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stripe)
        NSLayoutConstraint.activate([
            stripe.leadingAnchor.constraint(equalTo: leadingAnchor),
            stripe.topAnchor.constraint(equalTo: topAnchor),
            stripe.bottomAnchor.constraint(equalTo: bottomAnchor),
            stripe.widthAnchor.constraint(equalToConstant: 4)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = Palette.surface.cgColor
            layer?.borderColor = Palette.line.cgColor
        }
    }
    /// Entrada suave: sobe 10 pt e aparece, com atraso escalonado.
    func animateIn(delay: TimeInterval) {
        alphaValue = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, let layer = self.layer else { return }
            let slide = CABasicAnimation(keyPath: "transform.translation.y")
            slide.fromValue = -10
            slide.toValue = 0
            slide.duration = 0.32
            slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(slide, forKey: "arttSlide")
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.32
                self.animator().alphaValue = 1
            }
        }
    }
}

/// Vista com origem no topo, para listas que devem começar no alto do painel.
private final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// Vista que deixa os cliques passarem, exceto pelos controles que contém.
private final class PassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

/// Botão plano: "chip" amarelo para alternativas de correção, ou "link" discreto para ações secundárias.
private final class ChipButton: NSButton {
    enum Kind { case chip, link }
    var issue: CheckIssue?
    var replacement: String?
    private var kind = Kind.chip
    private var hovering = false { didSet { refresh() } }

    func configure(_ kind: Kind) {
        self.kind = kind
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 4
        alignment = .center
        setButtonType(.momentaryChange)
        refresh()
    }
    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        if kind == .chip { size.width += 20; size.height = 28 } else { size.height = 18 }
        return size
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func viewDidChangeEffectiveAppearance() { refresh() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    private func refresh() {
        let text: NSColor
        let font: NSFont
        var underline = 0
        switch kind {
        case .chip:
            text = hovering ? Palette.ink : .labelColor
            font = .systemFont(ofSize: 13, weight: .semibold)
        case .link:
            text = hovering ? .labelColor : .secondaryLabelColor
            font = .systemFont(ofSize: 11.5, weight: .medium)
            underline = hovering ? NSUnderlineStyle.single.rawValue : 0
        }
        attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: text, .font: font, .underlineStyle: underline])
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = kind == .chip ? (hovering ? Palette.yellow : Palette.soft).cgColor : NSColor.clear.cgColor
        }
    }
}

/// Faixa fina no topo da janela: um bloco amarelo que corre enquanto o motor trabalha.
private final class ActivityBar: NSView {
    private let block = CALayer()
    private var reasons: Set<String> = []
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        block.backgroundColor = Palette.yellow.cgColor
        block.opacity = 0
        layer?.addSublayer(block)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        block.frame = CGRect(x: 0, y: 0, width: max(80, bounds.width * 0.25), height: bounds.height)
    }
    func set(_ reason: String, _ active: Bool) {
        let was = !reasons.isEmpty
        if active { reasons.insert(reason) } else { reasons.remove(reason) }
        let now = !reasons.isEmpty
        guard was != now else { return }
        if now {
            let run = CABasicAnimation(keyPath: "position.x")
            run.fromValue = -block.bounds.width / 2
            run.toValue = bounds.width + block.bounds.width / 2
            run.duration = 1.1
            run.repeatCount = .infinity
            run.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            block.opacity = 1
            block.add(run, forKey: "arttRun")
        } else {
            block.removeAllAnimations()
            block.opacity = 0
        }
    }
}

/// What the suggestions panel shows when there is no finding to list.
private enum PanelState: Equatable {
    case blank, clean, starting
    case waiting(String)
    case problem(title: String, detail: String)
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSTextViewDelegate, NSWindowDelegate, NSGestureRecognizerDelegate {
    private let accent = Palette.yellow
    private let activity = ActivityBar()
    private var copyButton: NSButton!
    private var statusDot = NSView()
    private var statusAction: NSButton!
    private var charLabel: NSTextField!
    private var countBadge: NSTextField!
    private var emptyState: PassthroughView!
    private var gearMonitorItem: NSMenuItem!
    private let engine = LanguageEngine()
    private let monitorEngine = LanguageEngine()
    private let accessibility = AccessibilityBridge()
    private let dictionary = PersonalDictionary()
    private lazy var healthWindow = SystemHealthWindow()
    private var window: NSWindow!
    private var statusItem: NSStatusItem!
    private var textView: NSTextView!
    private var issuesStack: NSStackView!
    private var statusLabel: NSTextField!
    private var originLabel: NSTextField!
    private var countLabel: NSTextField!
    private var languageMenu: NSPopUpButton!
    private var reviewButton: NSButton!
    private var rewriteButton: NSButton!
    private var applyButton: NSButton!
    private var monitorMenu: NSMenuItem!
    private var hotKey: GlobalHotKey?
    private var snapshot: TextSnapshot?
    private var captureID = UUID()
    private var applyID = UUID()
    private var matches: [CheckIssue] = []
    // Findings the user dismissed, by rule and words, so they stay dismissed while the text is edited.
    private var ignored: Set<String> = []
    // Findings kept on screen after a suggestion is applied, until the background
    // recheck confirms or replaces them.
    private var optimistic: (text: String, matches: [CheckIssue])?
    private var shownState: PanelState?
    // How the engine says the optional AI is set up; nil until it answers.
    private var ai: AIStatus?
    private var probing = false
    // The status line still shows what the launch probe put there.
    private var launchStatus = true
    private var startingRetries = 0
    private var requestID = UUID()
    private var rewriteID = UUID()
    private var debounce: DispatchWorkItem?
    private var changingText = false
    private var monitorEnabled = false
    private var monitorTimer: Timer?
    private var monitorField: ObservedField?
    private var monitorStableSince = Date()
    private var monitorRequested: String?
    private var monitorRequestID = UUID()
    private var monitorBusy = false
    private var monitorRetryAfter = Date.distantPast
    private var monitorPanel: NSPanel!
    private var monitorLabel: NSTextField!
    private var monitorPreview: NSTextField!
    private var monitoredReviewText: String?

    private var language: String { languageMenu?.indexOfSelectedItem == 1 ? "pt-PT" : "pt-BR" }

    func applicationDidFinishLaunching(_ notification: Notification) {
        createMenus()
        createWindow()
        createMonitorPanel()
        NSApplication.shared.servicesProvider = self
        NSUpdateDynamicServices()
        hotKey = GlobalHotKey { [weak self] in self?.captureSelectedText() }
        let registered = hotKey?.register() ?? false
        if !registered { setStatus("O atalho está em uso por outro aplicativo. Use Revisar seleção no menu artt.") }
        monitorTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in self?.monitorTick() }
        window.alphaValue = 0
        showWindow()
        probeEngine()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.4
            window.animator().alphaValue = 1
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitorTimer?.invalidate()
        debounce?.cancel()
        engine.cancel()
        engine.cancelRewrite()
        monitorEngine.cancel()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // Coming back to the window is when the engine or the AI setup may have changed.
    func windowDidBecomeKey(_ notification: Notification) { probeEngine() }

    private var readyStatus: String {
        if let status = ai, status.configured, status.remote, let host = status.host {
            return "Pronto. A revisão acontece no seu Mac. Melhorar com IA envia o texto para \(host) só depois da sua confirmação."
        }
        return "Pronto. A revisão acontece no seu Mac e nenhuma alteração é automática."
    }

    /// Asks the engine whether it is running and where "Melhorar com IA" would send a text. No text is sent.
    private func probeEngine(attempt: Int = 0) {
        guard attempt > 0 || !probing else { return }
        probing = true
        monitorEngine.aiStatus { [weak self] result in
            guard let self = self else { return }
            self.probing = false
            switch result {
            case .success(let status):
                self.ai = status
                self.refreshAIControls()
                guard status.starting else { self.launchNote(self.readyStatus); return }
                self.launchNote(EngineError.starting.localizedDescription, busy: true)
                guard attempt < 40 else { return }
                self.probing = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.probeEngine(attempt: attempt + 1) }
            case .failure(let error):
                self.ai = nil
                self.refreshAIControls()
                self.launchNote(error.localizedDescription, error: true, health: true)
            }
        }
    }

    /// Writes to the status line only while nothing else has used it since launch.
    private func launchNote(_ text: String, error: Bool = false, busy: Bool = false, health: Bool = false) {
        guard launchStatus else { return }
        setStatus(text, error: error, busy: busy, health: health)
        launchStatus = true
    }

    /// The button says where the text goes: ↗ marks an API service outside this Mac.
    private func refreshAIControls() {
        guard rewriteButton != nil else { return }
        if let status = ai, status.configured, status.remote, let host = status.host {
            rewriteButton.title = "Melhorar com IA ↗"
            rewriteButton.toolTip = "Envia o texto do revisor para \(host) com a sua chave de API, depois da sua confirmação, e mostra uma prévia antes de aplicar (⇧⌘I)"
        } else {
            rewriteButton.title = "Melhorar com IA"
            rewriteButton.toolTip = ai == nil || ai?.starting == true ? "Gera uma versão melhorada e mostra uma prévia antes de aplicar (⇧⌘I)"
                : ai?.configured == true ? "Gera uma versão melhorada com a IA instalada neste Mac e mostra uma prévia antes de aplicar (⇧⌘I)"
                : "Opcional. Ative com engine/Instalar-IA.command (IA neste Mac) ou engine/Configurar-IA-API.command (sua chave de API)."
        }
    }

    private func createMenus() {
        let main = NSMenu()
        let appRoot = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(item("Sobre artt Corretor", action: #selector(about)))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Sair de artt Corretor", action: #selector(quit), key: "q"))
        appRoot.submenu = appMenu
        main.addItem(appRoot)
        let editRoot = NSMenuItem(title: "Editar", action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: "Editar")
        editMenu.addItem(withTitle: "Desfazer", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Recortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Colar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Selecionar tudo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editRoot.submenu = editMenu
        main.addItem(editRoot)
        let reviewRoot = NSMenuItem(title: "Revisão", action: nil, keyEquivalent: "")
        let reviewMenu = NSMenu(title: "Revisão")
        reviewMenu.addItem(item("Revisar texto", action: #selector(checkText), key: "\r"))
        reviewMenu.addItem(item("Colar e revisar", action: #selector(pasteAndReview), key: "v", mask: [.command, .shift]))
        reviewMenu.addItem(item("Próxima sugestão", action: #selector(nextSuggestion), key: "g"))
        reviewMenu.addItem(.separator())
        reviewMenu.addItem(item("Melhorar com IA", action: #selector(improveText), key: "i", mask: [.command, .shift]))
        reviewMenu.addItem(item("Copiar texto revisado", action: #selector(copyText), key: "c", mask: [.command, .shift]))
        reviewRoot.submenu = reviewMenu
        main.addItem(reviewRoot)
        let windowRoot = NSMenuItem(title: "Janela", action: nil, keyEquivalent: "")
        let windowMenu = NSMenu(title: "Janela")
        windowMenu.addItem(withTitle: "Minimizar", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Fechar", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowRoot.submenu = windowMenu
        main.addItem(windowRoot)
        NSApplication.shared.windowsMenu = windowMenu
        NSApplication.shared.mainMenu = main

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.title = "artt"
            button.font = .systemFont(ofSize: 14, weight: .semibold)
            button.toolTip = "artt Corretor — Control + Option + R"
        }
        let statusMenu = NSMenu()
        statusMenu.addItem(item("Abrir revisor", action: #selector(showWindow)))
        statusMenu.addItem(item("Saúde do sistema…", action: #selector(showHealth)))
        statusMenu.addItem(item("Revisar seleção  ⌃⌥R", action: #selector(captureSelectedText)))
        statusMenu.addItem(.separator())
        monitorMenu = item("Acompanhar campo ativo", action: #selector(toggleMonitor))
        statusMenu.addItem(monitorMenu)
        statusMenu.addItem(item("Permissão de Acessibilidade…", action: #selector(permission)))
        statusMenu.addItem(item("Dicionário pessoal…", action: #selector(showDictionary)))
        statusMenu.addItem(.separator())
        statusMenu.addItem(item("Sair", action: #selector(quit)))
        statusItem.menu = statusMenu
    }

    private func item(_ title: String, action: Selector, key: String = "", mask: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        if !key.isEmpty { item.keyEquivalentModifierMask = mask }
        return item
    }

    private func symbol(_ name: String, _ description: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: description)
    }

    private static let numberFormat: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.numberStyle = .decimal
        return f
    }()

    private var baseAttributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.28
        return [.font: NSFont.systemFont(ofSize: 16.5), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
    }

    private func style(_ button: NSButton, prominent: Bool) {
        if prominent {
            button.bezelColor = accent
            button.attributedTitle = NSAttributedString(string: button.title, attributes: [
                .foregroundColor: Palette.ink, .font: NSFont.systemFont(ofSize: 13, weight: .bold)])
        } else {
            button.bezelColor = nil
            button.attributedTitle = NSAttributedString(string: button.title, attributes: [
                .foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: 13)])
        }
    }

    /// Mantém controles e contador coerentes com o estado atual (texto vazio, seleção vinculada, tamanho).
    private func refreshChrome() {
        guard textView != nil, applyButton != nil else { return }
        let linked = snapshot != nil
        applyButton.isHidden = !linked
        style(copyButton, prominent: !linked)
        style(applyButton, prominent: true)
        style(reviewButton, prominent: false)
        emptyState.isHidden = !textView.string.isEmpty
        let count = textView.string.utf16.count
        charLabel.stringValue = (Self.numberFormat.string(from: NSNumber(value: count)) ?? "\(count)") + " / 20.000"
        charLabel.textColor = count > 20_000 ? .systemRed : .tertiaryLabelColor
    }

    private func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = .labelColor
        field.maximumNumberOfLines = 0
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    private func button(_ title: String, action: Selector, prominent: Bool = false) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        if prominent {
            button.bezelColor = accent
            button.attributedTitle = NSAttributedString(string: title, attributes: [
                .foregroundColor: Palette.ink, .font: NSFont.systemFont(ofSize: 13, weight: .bold)])
        }
        return button
    }

    private func createWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 740),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "artt Corretor"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 880, height: 620)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("arttMainWindow")
        window.backgroundColor = Palette.background
        let root = NSView()
        window.contentView = root
        activity.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(activity)
        NSLayoutConstraint.activate([
            activity.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            activity.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            activity.topAnchor.constraint(equalTo: root.topAnchor),
            activity.heightAnchor.constraint(equalToConstant: 3)
        ])
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18)
        ])

        // Cabeçalho: marca à esquerda; idioma e menu de opções à direita.
        let trafficSpace = NSView()
        trafficSpace.translatesAutoresizingMaskIntoConstraints = false
        trafficSpace.widthAnchor.constraint(equalToConstant: 62).isActive = true
        let brand = label("artt", size: 30, weight: .heavy)
        let mark = NSView()
        mark.wantsLayer = true
        mark.layer?.backgroundColor = accent.cgColor
        mark.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([mark.widthAnchor.constraint(equalToConstant: 8), mark.heightAnchor.constraint(equalToConstant: 8)])
        let tagline = label("Corretor de português", size: 14, weight: .medium)
        tagline.textColor = .secondaryLabelColor
        let flex = NSView()
        flex.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        languageMenu = NSPopUpButton()
        languageMenu.addItems(withTitles: ["Português · Brasil", "Português · Portugal"])
        languageMenu.selectItem(at: UserDefaults.standard.string(forKey: "artt.language") == "pt-PT" ? 1 : 0)
        languageMenu.target = self
        languageMenu.action = #selector(languageChanged)
        languageMenu.toolTip = "Idioma da revisão"
        let gear = NSPopUpButton(frame: .zero, pullsDown: true)
        gear.addItem(withTitle: "")
        gear.item(at: 0)?.image = symbol("ellipsis.circle", "Mais opções")
        (gear.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        gear.isBordered = false
        gear.toolTip = "Mais opções"
        gearMonitorItem = item("Acompanhar campo ativo", action: #selector(toggleMonitor))
        gear.menu?.addItem(gearMonitorItem)
        gear.menu?.addItem(item("Dicionário pessoal…", action: #selector(showDictionary)))
        gear.menu?.addItem(.separator())
        let themeRoot = NSMenuItem(title: "Aparência", action: nil, keyEquivalent: "")
        let themeMenu = NSMenu(title: "Aparência")
        for (index, name) in ["Automática (sistema)", "Clara", "Escura"].enumerated() {
            let choice = item(name, action: #selector(chooseAppearance(_:)))
            choice.tag = index
            choice.state = index == UserDefaults.standard.integer(forKey: "artt.appearance") ? .on : .off
            themeMenu.addItem(choice)
        }
        themeRoot.submenu = themeMenu
        gear.menu?.addItem(themeRoot)
        applyAppearance()
        gear.menu?.addItem(.separator())
        gear.menu?.addItem(item("Como capturar texto de outro app", action: #selector(captureHelp)))
        gear.menu?.addItem(item("Permissão de Acessibilidade…", action: #selector(permission)))
        gear.menu?.addItem(item("Saúde do sistema…", action: #selector(showHealth)))
        let header = NSStackView(views: [trafficSpace, brand, mark, tagline, flex, languageMenu, gear])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 10
        header.setCustomSpacing(3, after: brand)
        header.setCustomSpacing(14, after: mark)
        stack.addArrangedSubview(header)

        originLabel = label("Cole um texto ou selecione um trecho em outro app e pressione ⌃⌥R.", size: 12)
        originLabel.textColor = .secondaryLabelColor
        stack.addArrangedSubview(originLabel)

        // Editor (à esquerda) e sugestões (à direita).
        let panes = NSStackView()
        panes.orientation = .horizontal
        panes.spacing = 18
        panes.alignment = .top
        panes.translatesAutoresizingMaskIntoConstraints = false
        let editorCard = CardView(stripe: false)
        editorCard.translatesAutoresizingMaskIntoConstraints = false
        let editorScroll = NSScrollView()
        editorScroll.hasVerticalScroller = true
        editorScroll.drawsBackground = false
        editorScroll.borderType = .noBorder
        editorScroll.translatesAutoresizingMaskIntoConstraints = false
        textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 350))
        textView.isRichText = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: 16.5)
        textView.typingAttributes = baseAttributes
        textView.textContainerInset = NSSize(width: 20, height: 20)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude)
        textView.minSize = NSSize(width: 0, height: 350)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.allowsUndo = true
        textView.selectedTextAttributes = [.backgroundColor: accent, .foregroundColor: Palette.ink]
        textView.delegate = self
        editorScroll.documentView = textView
        editorCard.addSubview(editorScroll)

        // Estado vazio: orienta o primeiro passo e some ao digitar.
        emptyState = PassthroughView()
        emptyState.translatesAutoresizingMaskIntoConstraints = false
        let emptyTitle = label("Cole ou escreva seu texto", size: 22, weight: .bold)
        let emptyHint = label("A revisão começa sozinha quando você pausa a digitação.\nPara outro app, selecione o trecho e pressione ⌃⌥R.", size: 13)
        emptyHint.textColor = .secondaryLabelColor
        let pasteButton = button("Colar da área de transferência", action: #selector(pasteAndReview), prominent: true)
        pasteButton.image = symbol("doc.on.clipboard", "Colar")
        pasteButton.imagePosition = .imageLeading
        let emptyStack = NSStackView(views: [emptyTitle, emptyHint, pasteButton])
        emptyStack.orientation = .vertical
        emptyStack.alignment = .centerX
        emptyStack.spacing = 12
        emptyStack.translatesAutoresizingMaskIntoConstraints = false
        emptyTitle.alignment = .center
        emptyHint.alignment = .center
        emptyState.addSubview(emptyStack)
        editorCard.addSubview(emptyState)
        NSLayoutConstraint.activate([
            editorScroll.leadingAnchor.constraint(equalTo: editorCard.leadingAnchor),
            editorScroll.trailingAnchor.constraint(equalTo: editorCard.trailingAnchor),
            editorScroll.topAnchor.constraint(equalTo: editorCard.topAnchor),
            editorScroll.bottomAnchor.constraint(equalTo: editorCard.bottomAnchor),
            emptyState.leadingAnchor.constraint(equalTo: editorCard.leadingAnchor),
            emptyState.trailingAnchor.constraint(equalTo: editorCard.trailingAnchor),
            emptyState.topAnchor.constraint(equalTo: editorCard.topAnchor),
            emptyState.bottomAnchor.constraint(equalTo: editorCard.bottomAnchor),
            emptyStack.centerXAnchor.constraint(equalTo: emptyState.centerXAnchor),
            emptyStack.centerYAnchor.constraint(equalTo: emptyState.centerYAnchor, constant: -10),
            emptyStack.widthAnchor.constraint(lessThanOrEqualTo: emptyState.widthAnchor, constant: -48)
        ])

        let sidebar = NSStackView()
        sidebar.orientation = .vertical
        sidebar.alignment = .leading
        sidebar.spacing = 12
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        countLabel = label("Sugestões", size: 15, weight: .bold)
        countBadge = NSTextField(labelWithString: "")
        countBadge.font = .systemFont(ofSize: 11, weight: .bold)
        countBadge.textColor = Palette.ink
        countBadge.alignment = .center
        countBadge.wantsLayer = true
        countBadge.layer?.backgroundColor = accent.cgColor
        countBadge.layer?.cornerRadius = 9
        countBadge.isHidden = true
        countBadge.translatesAutoresizingMaskIntoConstraints = false
        countBadge.heightAnchor.constraint(equalToConstant: 18).isActive = true
        countBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 24).isActive = true
        let sideHeader = NSStackView(views: [countLabel, countBadge])
        sideHeader.orientation = .horizontal
        sideHeader.alignment = .centerY
        sideHeader.spacing = 8
        sidebar.addArrangedSubview(sideHeader)
        let issueScroll = NSScrollView()
        issueScroll.hasVerticalScroller = true
        issueScroll.drawsBackground = false
        issueScroll.translatesAutoresizingMaskIntoConstraints = false
        let issueDocument = FlippedView()
        issueDocument.translatesAutoresizingMaskIntoConstraints = false
        issuesStack = NSStackView()
        issuesStack.orientation = .vertical
        issuesStack.alignment = .leading
        issuesStack.spacing = 12
        issuesStack.translatesAutoresizingMaskIntoConstraints = false
        issueDocument.addSubview(issuesStack)
        issueScroll.documentView = issueDocument
        sidebar.addArrangedSubview(issueScroll)
        panes.addArrangedSubview(editorCard)
        panes.addArrangedSubview(sidebar)
        stack.addArrangedSubview(panes)
        NSLayoutConstraint.activate([
            panes.widthAnchor.constraint(equalTo: stack.widthAnchor),
            panes.heightAnchor.constraint(greaterThanOrEqualToConstant: 260),
            editorCard.heightAnchor.constraint(equalTo: panes.heightAnchor),
            sidebar.heightAnchor.constraint(equalTo: panes.heightAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 340),
            issueScroll.widthAnchor.constraint(equalTo: sidebar.widthAnchor),
            issueDocument.widthAnchor.constraint(equalTo: issueScroll.contentView.widthAnchor),
            issuesStack.leadingAnchor.constraint(equalTo: issueDocument.leadingAnchor, constant: 2),
            issuesStack.trailingAnchor.constraint(equalTo: issueDocument.trailingAnchor, constant: -10),
            issuesStack.topAnchor.constraint(equalTo: issueDocument.topAnchor),
            issuesStack.bottomAnchor.constraint(equalTo: issueDocument.bottomAnchor)
        ])

        // Estado: ponto colorido + mensagem; ação contextual quando o motor não responde.
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 4.5
        statusDot.layer?.backgroundColor = NSColor.systemGreen.cgColor
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([statusDot.widthAnchor.constraint(equalToConstant: 9), statusDot.heightAnchor.constraint(equalToConstant: 9)])
        statusLabel = label(readyStatus, size: 12)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.maximumNumberOfLines = 2
        statusAction = button("Ver saúde do sistema", action: #selector(showHealth))
        statusAction.controlSize = .small
        statusAction.isHidden = true
        let statusRow = NSStackView(views: [statusDot, statusLabel, statusAction])
        statusRow.orientation = .horizontal
        statusRow.alignment = .centerY
        statusRow.spacing = 8
        stack.addArrangedSubview(statusRow)

        // Ações: contador à esquerda; ação principal sempre à direita.
        charLabel = label("0 / 20.000", size: 11)
        charLabel.textColor = .tertiaryLabelColor
        let actionFlex = NSView()
        actionFlex.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        rewriteButton = button("Melhorar com IA", action: #selector(improveText))
        rewriteButton.image = symbol("sparkles", "IA")
        rewriteButton.imagePosition = .imageLeading
        refreshAIControls()
        reviewButton = button("Revisar", action: #selector(checkText))
        reviewButton.toolTip = "Revisar agora (⌘↩). A revisão também começa sozinha após uma pausa."
        copyButton = button("Copiar texto revisado", action: #selector(copyText))
        copyButton.toolTip = "⇧⌘C"
        applyButton = button("Substituir no original", action: #selector(applyText), prominent: true)
        applyButton.isEnabled = false
        applyButton.isHidden = true
        applyButton.toolTip = "Devolve o texto revisado ao trecho que você selecionou no outro app"
        let actionRow = NSStackView(views: [charLabel, actionFlex, rewriteButton, reviewButton, copyButton, applyButton])
        actionRow.orientation = .horizontal
        actionRow.alignment = .centerY
        actionRow.spacing = 10
        stack.addArrangedSubview(actionRow)

        NSLayoutConstraint.activate([
            originLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            statusRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            actionRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            statusLabel.widthAnchor.constraint(equalTo: statusRow.widthAnchor, constant: -190)
        ])
        panes.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        renderIssues(.clean)
        refreshChrome()
    }

    /// Aparência própria do app: 0 = sistema, 1 = clara, 2 = escura. Não altera o macOS.
    private func applyAppearance() {
        let mode = UserDefaults.standard.integer(forKey: "artt.appearance")
        NSApp.appearance = mode == 1 ? NSAppearance(named: .aqua) : (mode == 2 ? NSAppearance(named: .darkAqua) : nil)
    }

    @objc private func chooseAppearance(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.tag, forKey: "artt.appearance")
        applyAppearance()
        if let menu = sender.menu { menu.items.forEach { $0.state = $0.tag == sender.tag ? .on : .off } }
    }

    @objc private func pasteAndReview() {
        // A new paste request must disarm any previously captured destination,
        // including when the clipboard is empty or over the review limit.
        captureID = UUID()
        applyID = UUID()
        snapshot = nil
        applyButton.isEnabled = false
        originLabel.stringValue = "Nenhuma seleção vinculada. Cole o texto revisado manualmente no destino."
        refreshChrome()
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            setStatus("A área de transferência não tem texto.", error: true); return
        }
        guard text.utf16.count <= 20_000 else {
            setStatus("O texto colado passa de 20.000 caracteres. Revise em trechos menores.", error: true); return
        }
        setEditor(text)
        originLabel.stringValue = "Texto colado. Use Copiar texto revisado para levar as correções."
        window.makeFirstResponder(textView)
        checkText()
    }

    @objc private func nextSuggestion() {
        let list = visibleIssues.filter { $0.length > 0 && $0.snippet(in: textView.string) != nil }.sorted { $0.offset < $1.offset }
        guard !list.isEmpty else { setStatus("Não há sugestões para percorrer."); return }
        let current = textView.selectedRange().location
        let next = list.first { $0.offset > current } ?? list[0]
        textView.setSelectedRange(next.range)
        textView.scrollRangeToVisible(next.range)
        window.makeFirstResponder(textView)
    }

    @objc private func cardClicked(_ gesture: NSClickGestureRecognizer) {
        guard let issue = (gesture.view as? CardView)?.issue, issue.snippet(in: textView.string) != nil else { return }
        textView.setSelectedRange(issue.range)
        textView.scrollRangeToVisible(issue.range)
    }

    func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer, shouldAttemptToRecognizeWith event: NSEvent) -> Bool {
        guard let card = gestureRecognizer.view, let parent = card.superview else { return false }
        let point = parent.convert(event.locationInWindow, from: nil)
        // The card remains clickable, but its recognizer must not consume the
        // mouse-up that fires a suggestion or dictionary button.
        return !(card.hitTest(point) is NSButton)
    }

    @objc private func showWindow() {
        monitorPanel?.orderOut(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func showHealth() { healthWindow.show() }

    @objc private func captureSelectedText() {
        // A failed new capture must never leave an older target armed.
        applyID = UUID()
        cancelRewrite()
        snapshot = nil
        applyButton.isEnabled = false
        originLabel.stringValue = "Nenhuma seleção vinculada. Capture com ⌃⌥R ou cole o texto aqui."
        refreshChrome()
        let token = UUID()
        captureID = token
        // Capture happens before artt becomes the frontmost application, and AX
        // reads run on a serial background queue so an unresponsive app cannot
        // block the reviewer window or status-bar menu.
        accessibility.captureSelection { [weak self] result in
            guard let self = self, self.captureID == token else { return }
            switch result {
            case .success(let captured):
                self.snapshot = captured
                self.setEditor(captured.selected)
                self.originLabel.stringValue = "Seleção capturada de \(captured.appName). Revise aqui e confirme para substituir o trecho original."
                self.applyButton.isEnabled = true
                self.showWindow()
                self.checkText()
            case .failure(let error):
                self.showWindow()
                self.setStatus(error.localizedDescription, error: true)
            }
        }
    }

    private func setEditor(_ text: String) {
        debounce?.cancel()
        engine.cancel()
        cancelRewrite()
        requestID = UUID(); activity.set("review", false)
        ignored.removeAll()
        matches.removeAll()
        optimistic = nil
        startingRetries = 0
        changingText = true
        textView.string = text
        textView.textStorage?.setAttributes(baseAttributes, range: NSRange(location: 0, length: text.utf16.count))
        textView.undoManager?.removeAllActions()
        changingText = false
        renderIssues(.waiting("Revisão em andamento…"))
        refreshChrome()
    }

    @objc private func captureHelp() {
        setStatus("No aplicativo de origem, selecione o trecho e pressione Control + Option + R. A captura exige Acessibilidade. Também pode usar Revisar seleção no menu artt.")
    }

    @objc private func permission() {
        accessibility.requestPermission()
        setStatus("Adicione/ative artt Corretor em Acessibilidade. Depois volte ao texto e use ⌃⌥R.")
    }

    @objc private func languageChanged() {
        cancelRewrite()
        optimistic = nil
        UserDefaults.standard.set(language, forKey: "artt.language")
        invalidateMonitor()
        checkText()
    }

    func textDidChange(_ notification: Notification) {
        guard !changingText else { return }
        let quiet = optimistic?.text == textView.string
        if let kept = optimistic, quiet {
            matches = dictionary.filter(kept.matches, text: textView.string)
        } else {
            optimistic = nil
            matches = dictionary.filter(engine.reusableMatches(for: textView.string, language: language), text: textView.string)
        }
        requestID = UUID(); activity.set("review", false)
        engine.cancel()
        cancelRewrite()
        reviewButton.isEnabled = true
        // Cards that are still valid stay still while the user types; only new findings slide in later.
        renderIssues(quiet ? .clean : .waiting("Texto alterado. Atualizando a revisão…"), animated: false)
        refreshChrome()
        scheduleCheck()
    }

    private func scheduleCheck() {
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.checkText() }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
    }

    @objc private func checkText() {
        debounce?.cancel()
        let text = textView.string
        let token = UUID()
        requestID = token
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            // Nothing to review is not a failure: back to the waiting state.
            engine.cancel()
            activity.set("review", false)
            reviewButton.isEnabled = true
            matches = []
            optimistic = nil
            renderIssues(.clean)
            launchStatus = true
            probeEngine()
            return
        }
        reviewButton.isEnabled = false
        activity.set("review", true)
        // After an applied suggestion the recheck runs quietly behind the kept findings.
        let quiet = optimistic?.text == text
        if !quiet {
            optimistic = nil
            if startingRetries == 0 { setStatus("Analisando com o motor local…", busy: true) }
        }
        engine.check(text, language: language) { [weak self] result in
            guard let self = self, self.requestID == token, self.textView.string == text else { return }
            self.reviewButton.isEnabled = true
            self.activity.set("review", false)
            self.optimistic = nil
            switch result {
            case .success(let matches):
                self.startingRetries = 0
                let confirmed = self.dictionary.filter(matches, text: text)
                let signature: ([CheckIssue]) -> [String] = { $0.map { "\($0.identity)|\($0.replacements.map(\.value).joined(separator: "\u{1F}"))" } }
                // Same findings as already shown: leave the cards untouched.
                let same = signature(confirmed) == signature(self.matches)
                let shown = Set(self.visibleIssues.map(\.identity))
                self.matches = confirmed
                if !same || confirmed.isEmpty { self.renderIssues(.clean, except: shown) }
                let n = self.visibleIssues.count
                self.setStatus(n == 0 ? "Tudo certo. Nenhuma sugestão para este texto."
                    : "\(n) \(n == 1 ? "sugestão" : "sugestões") · escolha uma alternativa para aplicar no revisor.\(self.snapshot != nil ? " O original só muda quando você confirmar." : "")")
            case .failure(let error):
                self.matches = []
                self.reviewFailed(error as? EngineError ?? .unavailable)
            }
        }
    }

    private func reviewFailed(_ error: EngineError) {
        if error == .starting, startingRetries < 40 {
            // The engine was just opened: wait for it instead of reporting a failure.
            startingRetries += 1
            renderIssues(.starting)
            setStatus(error.localizedDescription, busy: true)
            let work = DispatchWorkItem { [weak self] in self?.checkText() }
            debounce = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
            return
        }
        startingRetries = 0
        switch error {
        case .oversized: renderIssues(.problem(title: "Texto longo demais", detail: "Revise trechos com até 20.000 caracteres."))
        case .starting: renderIssues(.problem(title: "Motor ainda iniciando", detail: "O motor local não ficou pronto a tempo. Clique em Revisar para tentar de novo."))
        default: renderIssues(.problem(title: "Revisão indisponível", detail: error.engineIsDown
            ? "O motor local não respondeu. Use “Ver saúde do sistema” abaixo para diagnosticar." : error.localizedDescription))
        }
        report(error)
    }

    private func report(_ error: Error) {
        setStatus(error.localizedDescription, error: true, health: (error as? EngineError)?.healthHelps ?? false)
    }

    private func rewriteEnded() {
        activity.set("rewrite", false)
        rewriteButton.isEnabled = true
    }

    /// Drops the AI request in flight; its answer, if it still comes, is ignored.
    private func cancelRewrite() {
        engine.cancelRewrite()
        rewriteID = UUID()
        rewriteEnded()
    }

    @objc private func improveText() {
        let original = textView.string
        guard !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { setStatus("Digite ou selecione um texto para melhorar com IA.", error: true); return }
        guard original.utf16.count <= 4_000 else { report(EngineError.aiOversized); return }
        let token = UUID()
        rewriteID = token
        rewriteButton.isEnabled = false
        activity.set("rewrite", true)
        setStatus("Conferindo como a IA está configurada…", busy: true)
        // Ask first where the text would go: an API service needs a yes before anything is sent.
        engine.aiStatus { [weak self] result in
            guard let self = self, self.rewriteID == token, self.textView.string == original else { return }
            switch result {
            case .failure(let error):
                self.rewriteEnded()
                self.report(error)
            case .success(let status):
                self.ai = status
                self.refreshAIControls()
                if status.starting || status.keyMissing || !status.configured {
                    self.rewriteEnded()
                    self.report(status.starting ? EngineError.starting : status.keyMissing ? EngineError.aiKeyMissing : EngineError.aiNotConfigured)
                } else {
                    self.sendRewrite(original, to: status.remote ? status.host : nil, token: token)
                }
            }
        }
    }

    /// host is the API service the engine reported; the text goes there only after the user agrees.
    private func sendRewrite(_ original: String, to host: String?, token: UUID) {
        if let host = host {
            let agreed = confirmRemote(host, characters: original.utf16.count)
            // The alert is modal, but a global shortcut may have replaced the text meanwhile.
            guard rewriteID == token, textView.string == original else { return }
            guard agreed else {
                cancelRewrite()
                setStatus("Envio cancelado. O texto não saiu do seu Mac.")
                return
            }
        }
        setStatus(host.map { "Aguardando a IA em \($0)… A revisão normal continua disponível." }
                  ?? "Consultando a IA neste Mac… A primeira resposta pode levar até um minuto.", busy: true)
        engine.rewrite(original, language: language, remoteHost: host) { [weak self] result in
            guard let self = self, self.rewriteID == token, self.textView.string == original else { return }
            switch result {
            case .success(let outcome):
                self.rewriteEnded()
                if outcome.unchanged { self.setStatus("A IA não encontrou nada para melhorar neste texto.") }
                else { self.previewRewrite(original: original, suggestion: outcome.text, host: outcome.remote ? host : nil, token: token) }
            case .failure(let error):
                // The setup changed to another API service after it was read: ask about the new destination.
                if case .remoteConsentRequired(let wanted)? = error as? EngineError, wanted != host {
                    self.sendRewrite(original, to: wanted, token: token)
                } else {
                    self.rewriteEnded()
                    self.report(error)
                }
            }
        }
    }

    private func confirmRemote(_ host: String, characters: Int) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Enviar este texto para \(host)?"
        let count = Self.numberFormat.string(from: NSNumber(value: characters)) ?? "\(characters)"
        alert.informativeText = "O texto do revisor (\(count) caracteres) sai do seu Mac e vai para esse serviço de IA, com a sua chave de API. A revisão normal continua acontecendo só no seu Mac."
        alert.addButton(withTitle: "Enviar para \(host)")
        alert.addButton(withTitle: "Cancelar").keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func previewRewrite(original: String, suggestion: String, host: String?, token: UUID) {
        let alert = NSAlert()
        alert.messageText = host.map { "Compare a sugestão da IA (\($0))" } ?? "Compare a sugestão da IA local"
        alert.informativeText = "A alteração será aplicada somente no revisor. Confira o texto antes de usá-lo."
        let comparison = NSStackView()
        comparison.orientation = .vertical
        comparison.alignment = .leading
        comparison.spacing = 6
        comparison.addArrangedSubview(label("Original", size: 12, weight: .semibold))
        comparison.addArrangedSubview(rewritePreview(original))
        comparison.addArrangedSubview(label("Sugestão", size: 12, weight: .semibold))
        comparison.addArrangedSubview(rewritePreview(suggestion))
        comparison.frame = NSRect(x: 0, y: 0, width: 560, height: 300)
        alert.accessoryView = comparison
        alert.addButton(withTitle: "Aplicar no revisor")
        alert.addButton(withTitle: "Descartar").keyEquivalent = "\u{1b}"
        guard alert.runModal() == .alertFirstButtonReturn else { setStatus("Sugestão de IA descartada."); return }
        guard rewriteID == token, textView.string == original else { setStatus("O texto mudou. Solicite uma nova sugestão.", error: true); return }
        let range = NSRange(location: 0, length: original.utf16.count)
        guard textView.shouldChangeText(in: range, replacementString: suggestion) else { setStatus("O revisor não permitiu a alteração.", error: true); return }
        textView.textStorage?.replaceCharacters(in: range, with: suggestion)
        textView.didChangeText()
        setStatus("Sugestão de IA aplicada no revisor. Confira o texto antes de usá-lo.")
    }

    private func rewritePreview(_ text: String) -> NSScrollView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 560, height: 120))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 540, height: 120))
        view.isEditable = false
        view.isRichText = false
        view.string = text
        view.font = .systemFont(ofSize: 12)
        scroll.documentView = view
        return scroll
    }

    private var visibleIssues: [CheckIssue] {
        let text = textView.string
        return ignored.isEmpty ? matches : matches.filter { !ignored.contains($0.ignoreKey(in: text)) }
    }

    private func stateCard(symbol name: String, title: String, detail: String, tint: NSColor? = nil) -> NSView {
        let icon = NSImageView()
        icon.image = symbol(name, title)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 30, weight: .semibold)
        icon.contentTintColor = tint ?? .tertiaryLabelColor
        let heading = label(title, size: 16, weight: .bold)
        let body = label(detail, size: 12)
        body.textColor = .secondaryLabelColor
        let box = NSStackView(views: [icon, heading, body])
        box.orientation = .vertical
        box.alignment = .leading
        box.spacing = 8
        box.edgeInsets = NSEdgeInsets(top: 10, left: 2, bottom: 10, right: 2)
        box.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            box.animator().alphaValue = 1
        }
        return box
    }

    private func categoryName(_ issue: CheckIssue) -> String {
        if issue.isSpelling { return "ORTOGRAFIA" }
        let id = (issue.rule.category?.id ?? "").uppercased()
        let type = (issue.rule.issueType ?? "").uppercased()
        if id.contains("PUNCT") || id.contains("TYPOGRAPHY") ||
           type.contains("PUNCT") || type.contains("TYPOGRAPH") { return "PONTUAÇÃO" }
        if id.contains("STYLE") || id.contains("REDUNDANCY") || id.contains("PLAIN") { return "ESTILO" }
        return "GRAMÁTICA"
    }

    /// state is what to say when there is nothing to list; cards in `shown` are already on screen and do not animate again.
    private func renderIssues(_ state: PanelState, animated: Bool = true, except shown: Set<String> = []) {
        let current = visibleIssues
        changingText = true
        textView.textStorage?.setAttributes(baseAttributes, range: NSRange(location: 0, length: textView.string.utf16.count))
        for issue in current where issue.length > 0 && issue.snippet(in: textView.string) != nil {
            textView.textStorage?.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue,
                                               .underlineColor: issue.isSpelling ? NSColor.systemRed : NSColor.systemOrange], range: issue.range)
        }
        changingText = false
        countBadge.stringValue = "\(current.count)"
        countBadge.isHidden = current.isEmpty
        if current.isEmpty {
            let effective = textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? PanelState.blank : state
            // The same card is already there: leave it, so nothing flickers while typing.
            if effective == shownState { return }
            shownState = effective
            issuesStack.arrangedSubviews.forEach { view in issuesStack.removeArrangedSubview(view); view.removeFromSuperview() }
            let card: NSView
            switch effective {
            case .blank:
                card = stateCard(symbol: "text.cursor", title: "Aguardando texto", detail: "As sugestões de ortografia, gramática e estilo aparecem aqui assim que você escrever ou colar algo.")
            case .clean:
                card = stateCard(symbol: "checkmark.circle.fill", title: "Tudo certo", detail: "Não encontramos nada para corrigir neste texto.", tint: Palette.yellow)
            case .starting:
                card = stateCard(symbol: "hourglass", title: "Motor iniciando…", detail: "O motor local leva alguns segundos para ficar pronto. A revisão começa sozinha.")
            case .waiting(let detail):
                card = stateCard(symbol: "ellipsis.circle", title: "Revisando…", detail: detail)
            case .problem(let title, let detail):
                card = stateCard(symbol: "exclamationmark.triangle.fill", title: title, detail: detail, tint: .systemRed)
            }
            issuesStack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: issuesStack.widthAnchor).isActive = true
            return
        }
        shownState = nil
        issuesStack.arrangedSubviews.forEach { view in issuesStack.removeArrangedSubview(view); view.removeFromSuperview() }
        var cardIndex = 0
        for issue in current.prefix(100) {
            let card = CardView(stripe: true)
            card.issue = issue
            let cardClick = NSClickGestureRecognizer(target: self, action: #selector(cardClicked(_:)))
            cardClick.delegate = self
            card.addGestureRecognizer(cardClick)
            let content = NSStackView()
            content.orientation = .vertical
            content.alignment = .leading
            content.spacing = 7
            content.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(content)
            let kind = label(categoryName(issue), size: 10, weight: .bold)
            kind.textColor = .secondaryLabelColor
            content.addArrangedSubview(kind)
            let snippet = issue.snippet(in: textView.string) ?? ""
            content.addArrangedSubview(label(snippet.isEmpty ? "Pontuação / inserção" : "“\(snippet)”", size: 15, weight: .semibold))
            let explanation = label(issue.message, size: 12)
            explanation.textColor = .secondaryLabelColor
            content.addArrangedSubview(explanation)
            let choices = Array(issue.replacements.prefix(4))
            if !choices.isEmpty {
                let long = choices.contains { $0.value.count > 14 } || choices.count > 3
                let row = NSStackView()
                row.orientation = long ? .vertical : .horizontal
                row.alignment = long ? .leading : .centerY
                row.spacing = 6
                for replacement in choices {
                    let chip = ChipButton(title: replacement.value.isEmpty ? "Remover trecho" : replacement.value, target: self, action: #selector(acceptSuggestion(_:)))
                    chip.configure(.chip)
                    chip.issue = issue
                    chip.replacement = replacement.value
                    row.addArrangedSubview(chip)
                }
                content.addArrangedSubview(row)
            } else {
                let manual = label("Revise este trecho manualmente.", size: 12)
                manual.textColor = .secondaryLabelColor
                content.addArrangedSubview(manual)
            }
            let tools = NSStackView()
            tools.orientation = .horizontal
            tools.spacing = 14
            let ignore = ChipButton(title: "Ignorar", target: self, action: #selector(ignoreSuggestion(_:)))
            ignore.configure(.link)
            ignore.issue = issue
            tools.addArrangedSubview(ignore)
            if issue.isSpelling, !snippet.isEmpty, snippet.rangeOfCharacter(from: .whitespacesAndNewlines) == nil {
                let add = ChipButton(title: "Adicionar ao dicionário", target: self, action: #selector(addToDictionary(_:)))
                add.configure(.link)
                add.issue = issue
                tools.addArrangedSubview(add)
            }
            content.addArrangedSubview(tools)
            issuesStack.addArrangedSubview(card)
            NSLayoutConstraint.activate([
                card.widthAnchor.constraint(equalTo: issuesStack.widthAnchor),
                content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
                content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
                content.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
                content.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12)
            ])
            for field in content.arrangedSubviews.compactMap({ $0 as? NSTextField }) {
                field.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
            }
            if animated && !shown.contains(issue.identity) {
                card.animateIn(delay: Double(min(cardIndex, 8)) * 0.05)
                cardIndex += 1
            }
        }
        if current.count > 100 { issuesStack.addArrangedSubview(label("Exibindo 100 sugestões. Corrija alguns trechos para continuar.", size: 12)) }
    }

    @objc private func acceptSuggestion(_ sender: ChipButton) {
        guard let issue = sender.issue, let replacement = sender.replacement,
              matches.contains(where: { $0.identity == issue.identity }),
              issue.snippet(in: textView.string) != nil else { return }
        guard textView.shouldChangeText(in: issue.range, replacementString: replacement) else { return }
        // Set before editing: didChangeText() reaches textDidChange synchronously.
        let after = (textView.string as NSString).replacingCharacters(in: issue.range, with: replacement)
        optimistic = (after, KeptFindings.afterApplying(issue, replacement: replacement, to: matches))
        textView.textStorage?.replaceCharacters(in: issue.range, with: replacement)
        textView.didChangeText()
        textView.setSelectedRange(NSRange(location: issue.offset, length: replacement.utf16.count))
        textView.scrollRangeToVisible(NSRange(location: issue.offset, length: replacement.utf16.count))
        setStatus(snapshot != nil ? "Sugestão aplicada no revisor. O trecho original só muda quando você clicar em Substituir no original."
                  : "Sugestão aplicada. Use Copiar texto revisado para levar o resultado.")
    }

    @objc private func ignoreSuggestion(_ sender: ChipButton) {
        guard let issue = sender.issue else { return }
        ignored.insert(issue.ignoreKey(in: textView.string))
        renderIssues(.clean, animated: false)
    }

    @objc private func addToDictionary(_ sender: ChipButton) {
        guard let issue = sender.issue, issue.isSpelling, let word = issue.snippet(in: textView.string) else { return }
        dictionary.add(word)
        matches = dictionary.filter(matches, text: textView.string)
        renderIssues(.clean, animated: false)
        setStatus("“\(word)” adicionado ao dicionário pessoal. Regras de gramática continuam ativas.")
        monitorRequested = nil
    }

    @objc private func copyText() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(textView.string, forType: .string)
        setStatus("Texto revisado copiado. Cole no aplicativo de destino quando quiser.")
        copyButton.title = "Copiado ✓"
        refreshChrome()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            self?.copyButton.title = "Copiar texto revisado"
            self?.refreshChrome()
        }
    }

    @objc private func applyText() {
        guard let snapshot = snapshot else { setStatus("Capture uma seleção de outro aplicativo primeiro."); return }
        applyButton.isEnabled = false
        let reviewed = textView.string
        let token = UUID()
        applyID = token
        accessibility.apply(reviewed, to: snapshot) { [weak self] result in
            guard let self = self, self.applyID == token else { return }
            switch result {
            case .success(let outcome):
                self.snapshot = nil
                self.originLabel.stringValue = "Seleção enviada a \(snapshot.appName). Capture novamente para outra alteração."
                switch outcome {
                case .verified: self.setStatus("Seleção substituída e conteúdo conferido em \(snapshot.appName).")
                case .acceptedUnverified: self.setStatus("\(snapshot.appName) aceitou a alteração, mas não permitiu confirmá-la por Acessibilidade. Confira o resultado no aplicativo.")
                }
            case .failure(let error):
                self.applyButton.isEnabled = true
                self.showWindow()
                self.setStatus(error.localizedDescription, error: true)
            }
        }
    }

    /// busy colours the dot while something is running; health offers "Ver saúde do sistema" next to the message.
    private func setStatus(_ text: String, error: Bool = false, busy: Bool = false, health: Bool = false) {
        launchStatus = false
        statusLabel.wantsLayer = true
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.22
        statusLabel.layer?.add(fade, forKey: "arttFade")
        statusLabel.stringValue = text
        statusLabel.toolTip = text
        statusLabel.textColor = error ? .systemRed : .secondaryLabelColor
        statusDot.layer?.backgroundColor = (error ? NSColor.systemRed : (busy ? accent : NSColor.systemGreen)).cgColor
        statusAction.isHidden = !health
        refreshChrome()
    }

    private func createMonitorPanel() {
        monitorPanel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 185),
                               styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        monitorPanel.title = "artt · Campo ativo"
        monitorPanel.level = .floating
        monitorPanel.hidesOnDeactivate = false
        monitorPanel.isFloatingPanel = true
        monitorPanel.isReleasedWhenClosed = false
        monitorPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        let root = NSView()
        root.addSubview(stack)
        monitorPanel.contentView = root
        monitorLabel = label("", size: 14, weight: .semibold)
        monitorPreview = label("", size: 12)
        monitorPreview.maximumNumberOfLines = 4
        monitorPreview.textColor = .secondaryLabelColor
        stack.addArrangedSubview(monitorLabel)
        stack.addArrangedSubview(monitorPreview)
        stack.addArrangedSubview(button("Abrir revisão", action: #selector(openMonitoredReview)))
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -12),
            monitorLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            monitorPreview.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        if let screen = NSScreen.main {
            monitorPanel.setFrameTopLeftPoint(NSPoint(x: screen.visibleFrame.maxX - 380, y: screen.visibleFrame.maxY - 30))
        }
    }

    @objc private func toggleMonitor() {
        monitorEnabled.toggle()
        monitorMenu.state = monitorEnabled ? .on : .off
        gearMonitorItem?.state = monitorEnabled ? .on : .off
        invalidateMonitor()
        if monitorEnabled {
            if !accessibility.isTrusted { accessibility.requestPermission() }
            setStatus("Acompanhamento ativo: campos editáveis de texto simples, após pausa na digitação. Textos ricos ou desconhecidos são ignorados. Nenhuma alteração automática.")
        } else {
            setStatus("Acompanhamento desligado.")
        }
    }

    private func invalidateMonitor() {
        monitorRequestID = UUID()
        monitorEngine.cancel()
        monitorField = nil
        monitorRequested = nil
        monitoredReviewText = nil
        monitorRetryAfter = .distantPast
        monitorPanel.orderOut(nil)
    }

    private func monitorTick() {
        guard monitorEnabled, !monitorBusy, Date() >= monitorRetryAfter else { return }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            // Working in the reviewer is not a request to examine external text.
            return
        }
        monitorBusy = true
        let token = monitorRequestID
        accessibility.observePlainField { [weak self] result in
            guard let self = self else { return }
            self.monitorBusy = false
            guard self.monitorEnabled, self.monitorRequestID == token else { return }
            guard case .success(let field) = result else { self.invalidateMonitor(); return }
            self.processObservedField(field)
        }
    }

    private func processObservedField(_ field: ObservedField) {
        let changed: Bool
        if let old = monitorField {
            changed = old.app.processIdentifier != field.app.processIdentifier || !accessibility.same(old.element, field.element) || old.text != field.text
        } else { changed = true }
        if changed {
            monitorRequestID = UUID()
            monitorEngine.cancel()
            monitorField = field
            monitorStableSince = Date()
            monitorRequested = nil
            monitoredReviewText = nil
            monitorPanel.orderOut(nil)
            return
        }
        guard Date().timeIntervalSince(monitorStableSince) >= 1.2, monitorRequested != field.text else { return }
        monitorRequested = field.text
        let token = UUID()
        monitorRequestID = token
        monitorEngine.check(field.text, language: language) { [weak self] result in
            guard let self = self, self.monitorEnabled, self.monitorRequestID == token else { return }
            self.accessibility.observePlainField { [weak self] observation in
            guard let self = self, self.monitorEnabled, self.monitorRequestID == token,
                  case .success(let current) = observation,
                  current.app.processIdentifier == field.app.processIdentifier,
                  self.accessibility.same(current.element, field.element), current.text == field.text else { return }
            switch result {
            case .success(let matches):
                let visible = self.dictionary.filter(matches, text: field.text)
                guard !visible.isEmpty else { self.monitorPanel.orderOut(nil); return }
                self.monitoredReviewText = field.text
                self.monitorLabel.stringValue = "\(visible.count) sugestão(ões) · \(field.app.localizedName ?? "Aplicativo")"
                self.monitorPreview.stringValue = visible.prefix(2).map { $0.message }.joined(separator: "\n")
                self.monitorPanel.orderFrontRegardless()
            case .failure(let error):
                self.monitorPanel.orderOut(nil)
                let reason = error as? EngineError
                // An empty or oversized field is simply not reviewed; it is asked again only after it changes.
                if reason == .empty || reason == .oversized { return }
                self.monitorRequested = nil
                self.monitorRetryAfter = Date().addingTimeInterval(reason == .starting ? 3 : 10)
                if reason != .starting {
                    self.setStatus("O motor local não respondeu ao acompanhamento do campo ativo. Nenhum texto saiu do seu Mac.", error: true, health: true)
                }
            }
            }
        }
    }

    @objc private func openMonitoredReview() {
        guard let text = monitoredReviewText, let field = monitorField else { return }
        // Opening a different text source disarms the previous destination now,
        // before the asynchronous AX read or an older apply callback can finish.
        applyID = UUID()
        captureID = UUID()
        snapshot = nil
        applyButton.isEnabled = false
        refreshChrome()
        let token = monitorRequestID
        accessibility.observePlainField { [weak self] result in
            guard let self = self, self.monitorRequestID == token,
                  case .success(let current) = result,
                  current.app.processIdentifier == field.app.processIdentifier,
                  self.accessibility.same(current.element, field.element), current.text == text else {
                self?.invalidateMonitor(); self?.setStatus("O campo acompanhado mudou. Capture uma seleção com ⌃⌥R."); return
            }
            self.setEditor(text)
            self.originLabel.stringValue = "Texto simples de \(field.app.localizedName ?? "Aplicativo"). Use Copiar texto revisado para devolver as alterações."
            self.monitorPanel.orderOut(nil)
            self.showWindow()
            self.checkText()
        }
    }

    // Invoked only through macOS Services after the user selects its menu item.
    // The pasteboard supplied by Services is distinct from automatic clipboard reads.
    @objc(reviewSelection:userData:error:)
    func reviewSelection(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        applyID = UUID()
        cancelRewrite()
        captureID = UUID()
        snapshot = nil
        applyButton.isEnabled = false
        originLabel.stringValue = "Nenhuma seleção vinculada. Textos recebidos por Serviços são devolvidos por copiar e colar."
        refreshChrome()
        guard let text = pasteboard.string(forType: .string), !text.isEmpty else {
            error.pointee = "Selecione um texto antes de usar Revisar com artt." as NSString
            return
        }
        guard text.utf16.count <= 20_000 else {
            error.pointee = "Selecione um trecho com até 20.000 caracteres." as NSString
            return
        }
        setEditor(text)
        originLabel.stringValue = "Texto recebido por Serviços do macOS. Copie o texto revisado e cole manualmente no aplicativo de origem."
        showWindow()
        checkText()
    }

    @objc private func showDictionary() {
        let alert = NSAlert()
        alert.messageText = "Dicionário pessoal artt"
        alert.informativeText = dictionary.words.isEmpty ? "Seu dicionário está vazio. Adicione uma palavra a partir de uma sugestão de ortografia." : dictionary.words.sorted().joined(separator: ", ")
        alert.addButton(withTitle: "Fechar")
        if !dictionary.words.isEmpty { alert.addButton(withTitle: "Limpar dicionário") }
        if alert.runModal() == .alertSecondButtonReturn {
            dictionary.clear()
            monitorRequested = nil
            checkText()
        }
    }

    @objc private func about() {
        let alert = NSAlert()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        alert.messageText = "artt Corretor · \(version)"
        alert.informativeText = "Português do Brasil e de Portugal com motor local. Melhorar com IA é opcional: usa um modelo instalado neste Mac ou, se você configurar, um serviço de API com a sua própria chave — sempre depois do seu clique, com confirmação antes de enviar e prévia antes de aplicar. O texto revisado fica só na memória; somente preferências e palavras do dicionário são salvas."
        alert.addButton(withTitle: "Fechar")
        alert.runModal()
    }

    @objc private func quit() { NSApplication.shared.terminate(nil) }

    #if ARTT_TEST
    // Only compiled by the AppKit integration test to exercise real suggestion
    // cards without depending on which rules the installed engine currently emits.
    func loadIssuesForTesting(_ issues: [CheckIssue], text: String) {
        setEditor(text)
        matches = issues
        renderIssues(.clean)
    }
    #endif
}
