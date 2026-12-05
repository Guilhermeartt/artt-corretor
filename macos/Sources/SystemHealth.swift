import Cocoa

private final class TopAlignedStackView: NSStackView {
    override var isFlipped: Bool { true }
}

private struct HealthResponse: Decodable {
    let status: String
    let aiConfigured: Bool?
    let aiModel: String?
    // Present when the optional AI is an API service instead of a model on this Mac.
    let aiRemote: Bool?
    let aiHost: String?
    let aiKeyMissing: Bool?
}

private struct OllamaModel: Decodable {
    let name: String
    let size: Int64?
    let remoteModel: String?
    let remoteHost: String?
    enum CodingKeys: String, CodingKey {
        case name, size
        case remoteModel = "remote_model"
        case remoteHost = "remote_host"
    }
}

private struct OllamaList: Decodable { let models: [OllamaModel] }

private struct Probe<T> {
    let value: T?
    let milliseconds: Int?
    let error: String?
}

private struct SystemSnapshot {
    let checkedAt: Date
    let engine: Probe<HealthResponse>
    let installed: Probe<OllamaList>
    let loaded: Probe<OllamaList>
    let service: OllamaServicePaths?
}

private struct OllamaServicePaths {
    let models: URL
    let executable: URL
    var volume: URL? {
        let parts = models.pathComponents
        guard parts.count > 2, parts[1] == "Volumes" else { return nil }
        return URL(fileURLWithPath: "/Volumes/\(parts[2])", isDirectory: true)
    }
}

/// Lightweight loopback probes. No user text is sent, and no model generation is started.
private final class HealthProbeClient: NSObject, URLSessionTaskDelegate {
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2
        config.timeoutIntervalForResource = 3
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    func load(completion: @escaping (SystemSnapshot) -> Void) {
        let service = Self.configuredServicePaths()
        let group = DispatchGroup()
        let lock = NSLock()
        var engine = Probe<HealthResponse>(value: nil, milliseconds: nil, error: "Sem resposta")
        var installed = Probe<OllamaList>(value: nil, milliseconds: nil, error: "Sem resposta")
        var loaded = Probe<OllamaList>(value: nil, milliseconds: nil, error: "Sem resposta")
        group.enter()
        request("http://127.0.0.1:8081/v1/health", as: HealthResponse.self) { result in
            lock.lock(); engine = result; lock.unlock(); group.leave()
        }
        group.enter()
        request("http://127.0.0.1:11434/api/tags", as: OllamaList.self) { result in
            lock.lock(); installed = result; lock.unlock(); group.leave()
        }
        group.enter()
        request("http://127.0.0.1:11434/api/ps", as: OllamaList.self) { result in
            lock.lock(); loaded = result; lock.unlock(); group.leave()
        }
        group.notify(queue: .main) {
            completion(SystemSnapshot(checkedAt: Date(), engine: engine, installed: installed,
                                      loaded: loaded, service: service))
        }
    }

    private func request<T: Decodable>(_ address: String, as type: T.Type,
                                       completion: @escaping (Probe<T>) -> Void) {
        let started = Date()
        var request = URLRequest(url: URL(string: address)!)
        request.timeoutInterval = 2
        let task = session.dataTask(with: request) { data, response, error in
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            guard error == nil, let http = response as? HTTPURLResponse,
                  let data = data, data.count <= 1_000_000,
                  let value = try? JSONDecoder().decode(T.self, from: data) else {
                completion(Probe(value: nil, milliseconds: elapsed, error: "Sem resposta válida"))
                return
            }
            // Health can return 503 with valid component information.
            guard http.statusCode == 200 || (T.self == HealthResponse.self && http.statusCode == 503) else {
                completion(Probe(value: nil, milliseconds: elapsed, error: "HTTP \(http.statusCode)"))
                return
            }
            completion(Probe(value: value, milliseconds: elapsed, error: nil))
        }
        task.resume()
    }

    private static func configuredServicePaths() -> OllamaServicePaths? {
        let plist = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.artt.ollama.plist")
        guard let data = try? Data(contentsOf: plist),
              let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let root = object as? [String: Any],
              let env = root["EnvironmentVariables"] as? [String: String],
              env["OLLAMA_HOST"] == "127.0.0.1:11434",
              let path = env["OLLAMA_MODELS"], path.hasPrefix("/"), !path.contains("\0"),
              let arguments = root["ProgramArguments"] as? [String],
              let executable = arguments.first, executable.hasPrefix("/"), !executable.contains("\0") else { return nil }
        return OllamaServicePaths(models: URL(fileURLWithPath: path, isDirectory: true),
                                  executable: URL(fileURLWithPath: executable))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class SystemHealthWindow: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let client = HealthProbeClient()
    private let badge = NSTextField(labelWithString: "Aguardando verificação")
    private let checked = NSTextField(labelWithString: "Ainda não verificado")
    private let components = NSStackView()
    private let modelPath = NSTextField(wrappingLabelWithString: "—")
    private let copyButton = NSButton(title: "Copiar caminho", target: nil, action: nil)
    private let revealButton = NSButton(title: "Mostrar no Finder", target: nil, action: nil)
    private let refreshButton = NSButton(title: "Verificar agora", target: nil, action: nil)
    private var currentDirectory: URL?
    private var requestID = UUID()
    private var refreshTimer: Timer?

    override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 650, height: 520),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Saúde do sistema · artt"
        window.minSize = NSSize(width: 560, height: 440)
        window.isReleasedWhenClosed = false
        window.center()
        super.init()
        window.delegate = self
        buildUI()
    }

    deinit { refreshTimer?.invalidate() }

    func show() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        refresh()
        if refreshTimer == nil {
            refreshTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
                guard let self = self, self.window.isVisible else { return }
                self.refresh()
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        refreshTimer?.invalidate()
        refreshTimer = nil
        requestID = UUID()
    }

    private func buildUI() {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        window.contentView = scroll
        let root = TopAlignedStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 14
        root.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        scroll.documentView = root
        root.translatesAutoresizingMaskIntoConstraints = false
        root.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true

        let heading = NSTextField(labelWithString: "Saúde do sistema")
        heading.font = .systemFont(ofSize: 24, weight: .bold)
        root.addArrangedSubview(heading)
        let summary = NSTextField(wrappingLabelWithString: "Estado dos serviços locais e do modelo de IA. A verificação não envia texto nem carrega o modelo.")
        summary.textColor = .secondaryLabelColor
        root.addArrangedSubview(summary)

        let top = NSStackView(views: [badge, NSView(), refreshButton])
        top.orientation = .horizontal
        top.alignment = .centerY
        top.spacing = 12
        badge.font = .systemFont(ofSize: 15, weight: .semibold)
        refreshButton.target = self
        refreshButton.action = #selector(refreshAction)
        root.addArrangedSubview(top)
        top.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -48).isActive = true
        checked.font = .systemFont(ofSize: 12)
        checked.textColor = .secondaryLabelColor
        root.addArrangedSubview(checked)

        components.orientation = .vertical
        components.alignment = .leading
        components.spacing = 12
        root.addArrangedSubview(components)
        components.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -48).isActive = true

        let pathHeading = NSTextField(labelWithString: "Onde está o modelo de IA")
        pathHeading.font = .systemFont(ofSize: 16, weight: .semibold)
        root.addArrangedSubview(pathHeading)
        modelPath.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        modelPath.textColor = .secondaryLabelColor
        modelPath.maximumNumberOfLines = 0
        root.addArrangedSubview(modelPath)
        modelPath.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -48).isActive = true

        copyButton.target = self
        copyButton.action = #selector(copyPath)
        revealButton.target = self
        revealButton.action = #selector(revealPath)
        let actions = NSStackView(views: [copyButton, revealButton])
        actions.orientation = .horizontal
        actions.spacing = 8
        root.addArrangedSubview(actions)
        copyButton.isEnabled = false
        revealButton.isEnabled = false
    }

    @objc private func refreshAction() { refresh() }

    private func refresh() {
        let token = UUID()
        requestID = token
        refreshButton.isEnabled = false
        badge.stringValue = "Verificando…"
        badge.textColor = .secondaryLabelColor
        checked.stringValue = "Consultando os serviços locais"
        components.arrangedSubviews.forEach { components.removeArrangedSubview($0); $0.removeFromSuperview() }
        client.load { [weak self] result in
            guard let self = self, self.requestID == token else { return }
            self.refreshButton.isEnabled = true
            self.render(result)
        }
    }

    private func render(_ snapshot: SystemSnapshot) {
        let format = DateFormatter()
        format.locale = Locale(identifier: "pt_BR")
        format.dateFormat = "dd/MM/yyyy 'às' HH:mm:ss"
        checked.stringValue = "Verificado em \(format.string(from: snapshot.checkedAt))"
        let health = snapshot.engine.value
        let engineHealthy = health?.status == "ok"
        let starting = health?.status == "starting"
        let model = health?.aiModel
        let remote = health?.aiRemote == true
        addRow("Motor e LanguageTool", engineHealthy ? "Ativos · \(snapshot.engine.milliseconds ?? 0) ms"
               : starting ? "Iniciando · a revisão começa em alguns segundos" : "Parados · abra engine/Iniciar-Motor.command",
               healthy: engineHealthy, neutral: starting)
        // AI is optional: without it the review is complete, so its absence is not a warning.
        let aiReady: Bool
        var aiAbsent = false
        if remote {
            aiReady = renderAPI(health, engineHealthy: engineHealthy)
        } else if health?.aiConfigured == true || snapshot.service != nil {
            aiReady = renderLocal(snapshot, model: model)
        } else {
            aiReady = false
            aiAbsent = engineHealthy
            addRow("IA (opcional)", health == nil ? "Sem resposta do motor"
                   : "Não configurada. Use engine/Instalar-IA.command (IA neste Mac) ou engine/Configurar-IA-API.command (sua chave de API).",
                   healthy: false, neutral: true)
            showNoModel("Nenhum modelo de IA está configurado neste Mac.")
        }
        if !engineHealthy {
            badge.stringValue = starting ? "● Motor iniciando…" : "● Atenção: motor parado"
            badge.textColor = starting ? .systemOrange : .systemRed
        } else {
            badge.stringValue = aiReady ? "● Pronto para revisar e usar IA" : aiAbsent ? "● Revisão pronta · IA opcional não configurada" : "● Revisão pronta · confira a IA"
            badge.textColor = aiReady || aiAbsent ? .systemGreen : .systemOrange
        }
    }

    /// AI through an API service: there is no model on this Mac, only the address and the key in the Keychain.
    private func renderAPI(_ health: HealthResponse?, engineHealthy: Bool) -> Bool {
        let host = LanguageEngine.validHost(health?.aiHost)
        let keyMissing = health?.aiKeyMissing == true
        addRow("IA por API", host.map { "Serviço: \($0)" + (health?.aiModel.map { " · modelo \($0)" } ?? "") }
               ?? "Endereço do serviço inválido · refaça engine/Configurar-IA-API.command", healthy: host != nil)
        addRow("Chave de API", keyMissing ? "Não encontrada no Keychain · abra engine/Configurar-IA-API.command"
               : "Guardada no Keychain do macOS. O artt nunca mostra nem copia a chave.", healthy: !keyMissing)
        addRow("Envio de texto", "Somente quando você clica em Melhorar com IA e confirma o envio. A revisão normal não usa a internet.",
               healthy: false, neutral: true)
        showNoModel("A IA está configurada por API\(host.map { " (\($0))" } ?? ""). Nenhum modelo fica guardado neste Mac.")
        return engineHealthy && host != nil && !keyMissing && health?.aiConfigured == true
    }

    /// AI on this Mac: the Ollama service of artt, the configured model and where its files are.
    private func renderLocal(_ snapshot: SystemSnapshot, model: String?) -> Bool {
        let configured = snapshot.engine.value?.aiConfigured == true && model != nil
        let installed = model.flatMap { name in snapshot.installed.value?.models.first(where: { $0.name == name && ($0.size ?? 0) > 0 && $0.remoteModel == nil && $0.remoteHost == nil }) }
        let loaded = model.flatMap { name in snapshot.loaded.value?.models.contains(where: { $0.name == name }) }
        let ollamaOnline = snapshot.installed.value != nil
        let storageReady = snapshot.service.map { service in
            FileManager.default.fileExists(atPath: service.models.path)
                && FileManager.default.isExecutableFile(atPath: service.executable.path)
                && (service.volume.map { FileManager.default.fileExists(atPath: $0.path) } ?? true)
        } ?? false
        addRow("Ollama local", ollamaOnline ? "Ativo · \(snapshot.installed.milliseconds ?? 0) ms" : "Sem resposta · abra engine/Iniciar-Motor.command para iniciar o serviço", healthy: ollamaOnline)
        addRow("Modelo configurado", configured ? model! : snapshot.engine.value == nil ? "Sem resposta do motor" : "IA não configurada · execute engine/Instalar-IA.command", healthy: configured)
        addRow("Modelo baixado", !configured ? "Aguardando configuração" :
               snapshot.installed.value == nil ? "Não foi possível consultar o Ollama" :
               installed != nil ? "Sim · \(ByteCountFormatter.string(fromByteCount: installed!.size ?? 0, countStyle: .file))" : "Não encontrado no Ollama local",
               healthy: installed != nil)
        let loadedText: String
        if !configured || !ollamaOnline { loadedText = "Não verificado" }
        else if snapshot.loaded.value == nil { loadedText = "Não foi possível consultar a memória" }
        else { loadedText = loaded == true ? "Carregado na memória" : "Em repouso · carrega quando usado" }
        addRow("IA na memória", loadedText, healthy: loaded == true, neutral: loaded == false)

        currentDirectory = snapshot.service?.models
        if let service = snapshot.service {
            let directory = service.models
            let manifest = model.flatMap(Self.manifestPath).map { directory.appendingPathComponent($0) }
            let exists = FileManager.default.fileExists(atPath: directory.path)
            let specific = manifest.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            if let volume = service.volume {
                let mounted = FileManager.default.fileExists(atPath: volume.path)
                addRow("Volume dos modelos", mounted ? "Montado · \(volume.path)" : "Não montado · conecte \(volume.lastPathComponent)", healthy: mounted)
            }
            let executablePresent = FileManager.default.isExecutableFile(atPath: service.executable.path)
            addRow("Runtime Ollama", executablePresent ? "Encontrado" : "Binário não encontrado", healthy: executablePresent)
            modelPath.stringValue = "Pasta dos modelos: \(directory.path)\n"
                + (manifest.map { "Manifesto de \(model ?? "modelo"): \($0.path)\n" } ?? "")
                + "Arquivos binários: \(directory.appendingPathComponent("blobs").path)\nRuntime Ollama: \(service.executable.path)\n"
                + (exists ? "Pasta presente" : "Pasta não encontrada") + (specific ? " · manifesto do modelo presente" : "")
            copyButton.isEnabled = true
            revealButton.isEnabled = exists
        } else {
            showNoModel("O caminho do modelo não foi encontrado na configuração do serviço artt. Consulte ~/Library/LaunchAgents/com.artt.ollama.plist.")
        }
        return configured && installed != nil && storageReady
    }

    private func showNoModel(_ text: String) {
        currentDirectory = nil
        modelPath.stringValue = text
        copyButton.isEnabled = false
        revealButton.isEnabled = false
    }

    /// Where Ollama keeps the manifest of a model such as "qwen3:4b"; nil when the name is not a plain one.
    private static func manifestPath(_ model: String) -> String? {
        let parts = model.split(separator: ":", maxSplits: 1).map(String.init)
        guard let name = parts.first, !name.isEmpty else { return nil }
        let path = (name.contains("/") ? name : "library/" + name) + "/" + (parts.count > 1 ? parts[1] : "latest")
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-/")
        guard path.unicodeScalars.allSatisfy(allowed.contains), !path.contains(".."), !path.contains("//") else { return nil }
        return "manifests/registry.ollama.ai/" + path
    }

    private func addRow(_ title: String, _ detail: String, healthy: Bool, neutral: Bool = false) {
        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 3
        let name = NSTextField(labelWithString: "\(healthy ? "●" : neutral ? "○" : "!")  \(title)")
        name.font = .systemFont(ofSize: 13, weight: .semibold)
        name.textColor = healthy ? .systemGreen : (neutral ? .secondaryLabelColor : .systemOrange)
        let text = NSTextField(wrappingLabelWithString: detail)
        text.font = .systemFont(ofSize: 12)
        text.textColor = .secondaryLabelColor
        container.addArrangedSubview(name)
        container.addArrangedSubview(text)
        components.addArrangedSubview(container)
    }

    @objc private func copyPath() {
        guard let directory = currentDirectory else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(directory.path, forType: .string)
    }

    @objc private func revealPath() {
        guard let directory = currentDirectory, FileManager.default.fileExists(atPath: directory.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([directory])
    }
}
