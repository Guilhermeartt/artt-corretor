import Foundation

struct Replacement: Decodable {
    let value: String
}

struct Rule: Decodable {
    struct Category: Decodable { let id: String; let name: String }
    let id: String
    let description: String
    let issueType: String?
    let category: Category?
}

struct CheckIssue: Decodable {
    let message: String
    let shortMessage: String?
    let offset: Int
    let length: Int
    let replacements: [Replacement]
    let rule: Rule

    var range: NSRange { NSRange(location: offset, length: length) }
    var isSpelling: Bool { rule.issueType?.lowercased() == "misspelling" }
    var identity: String { "\(rule.id):\(offset):\(length)" }

    func moved(by delta: Int) -> CheckIssue {
        CheckIssue(message: message, shortMessage: shortMessage, offset: offset + delta, length: length,
                   replacements: replacements, rule: rule)
    }

    /// Identifies a dismissed finding by its rule and words, so "Ignorar" survives later edits.
    func ignoreKey(in text: String) -> String {
        let ns = text as NSString
        let from = length > 0 ? offset : max(0, offset - 20)
        guard from >= 0, offset + length <= ns.length, from <= offset + length else { return rule.id }
        return rule.id + "\n" + ns.substring(with: NSRange(location: from, length: offset + length - from))
    }

    func snippet(in text: String) -> String? {
        let ns = text as NSString
        guard offset >= 0, length >= 0, offset <= ns.length,
              length <= ns.length - offset,
              Range(range, in: text) != nil else { return nil }
        return ns.substring(with: range)
    }
}

struct CheckResponse: Decodable { let matches: [CheckIssue] }

/// Every check sends the whole text, so the answer never differs from a first review.
/// These helpers only decide which earlier findings stay on screen while it is on its way.
enum KeptFindings {
    private static let sentenceEnd = try! NSRegularExpression(pattern: "(?:[.!?]+(?:[ \\t]+|(?=\\n)|$)|\\n+)")

    /// Findings outside the edited sentences (and their neighbours), shifted by the size of the edit.
    static func carryOver(previous: String, current: String, matches: [CheckIssue]) -> (unchanged: Bool, matches: [CheckIssue]) {
        if previous == current { return (true, matches) }
        let old = previous as NSString, new = current as NSString
        var prefix = 0
        while prefix < old.length && prefix < new.length && old.character(at: prefix) == new.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < old.length - prefix && suffix < new.length - prefix &&
                old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix) { suffix += 1 }
        var boundaries = [0]
        for match in sentenceEnd.matches(in: current, range: NSRange(location: 0, length: new.length)) {
            let boundary = NSMaxRange(match.range)
            if boundary > boundaries.last! { boundaries.append(boundary) }
        }
        if boundaries.last != new.length { boundaries.append(new.length) }
        let before = boundaries.filter { $0 <= prefix }
        let start = before[max(0, before.count - 2)]
        let after = boundaries.filter { $0 >= new.length - suffix }
        let end = after[min(1, after.count - 1)]
        let delta = new.length - old.length
        let oldEnd = end - delta
        let kept = matches.compactMap { issue -> CheckIssue? in
            if issue.offset + issue.length < start { return issue }
            if issue.offset <= oldEnd { return nil }
            return issue.moved(by: delta)
        }
        return (false, kept)
    }

    /// After one suggestion is applied the other findings of the last scan stay
    /// valid: drop the applied one (and anything overlapping the replaced range)
    /// and shift what comes after it. The recheck confirms them later.
    static func afterApplying(_ applied: CheckIssue, replacement: String, to matches: [CheckIssue]) -> [CheckIssue] {
        let end = applied.offset + applied.length
        let delta = replacement.utf16.count - applied.length
        return matches.compactMap { issue -> CheckIssue? in
            if issue.identity == applied.identity { return nil }
            if issue.offset >= end && !(issue.length == 0 && issue.offset == applied.offset) { return issue.moved(by: delta) }
            return issue.offset + issue.length <= applied.offset && issue.offset < applied.offset ? issue : nil
        }
    }
}

enum EngineError: LocalizedError, Equatable {
    case invalidResponse, status(Int), unavailable, starting, oversized, empty
    case aiNotConfigured, aiKeyMissing, aiKeyRejected, aiProviderLimit, aiRequestRejected, aiNetwork, aiLimit
    case aiSuperseded, aiOversized, aiUnsafeRewrite, aiCheckFailed
    /// host is the API service the text was sent to; nil for the model on this Mac.
    case aiUnavailable(host: String?), aiTimeout(host: String?)
    /// The engine would send the text to this API service and needs the user's agreement first.
    case remoteConsentRequired(host: String)

    /// The rule engine itself is not answering, so "Ver saúde do sistema" is the next step.
    var engineIsDown: Bool {
        switch self {
        case .unavailable, .status, .invalidResponse: return true
        default: return false
        }
    }

    /// "Ver saúde do sistema" shows what is wrong: the engine, Ollama, the model or the API key.
    var healthHelps: Bool {
        switch self {
        case .aiNotConfigured, .aiKeyMissing, .aiUnavailable(host: .none): return true
        default: return engineIsDown
        }
    }

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "O motor respondeu em um formato inesperado."
        case .status(let code): return "O motor local retornou HTTP \(code)."
        case .unavailable: return "O motor local está parado. Abra engine/Iniciar-Motor.command (ou Instalar-Motor.command na primeira vez)."
        case .starting: return "O motor local está iniciando. A revisão começa em alguns segundos."
        case .oversized: return "Revise trechos com até 20.000 caracteres."
        case .empty: return "Digite ou selecione um texto para revisar."
        case .aiNotConfigured: return "A IA não está ativada. Use engine/Instalar-IA.command (IA neste Mac) ou engine/Configurar-IA-API.command (sua chave de API)."
        case .aiKeyMissing: return "Não há chave de API guardada no Keychain. Abra engine/Configurar-IA-API.command para cadastrá-la."
        case .aiKeyRejected: return "O serviço de IA recusou a chave de API. Cadastre uma chave válida em engine/Configurar-IA-API.command."
        case .aiProviderLimit: return "O serviço de IA informou limite de uso ou falta de crédito. Confira sua conta no provedor ou tente mais tarde."
        case .aiRequestRejected: return "O serviço de IA recusou o pedido. Confira o nome do modelo em engine/Configurar-IA-API.command."
        case .aiNetwork: return "Não foi possível conectar ao serviço de IA. Confira sua internet."
        case .aiLimit: return "Limite de segurança do artt atingido: 60 envios a cada 10 minutos e 500 por dia. Tente mais tarde."
        case .aiSuperseded: return "Outro pedido de IA começou e este foi cancelado. Tente de novo."
        case .aiOversized: return "A IA aceita trechos com até 4.000 caracteres."
        case .aiUnsafeRewrite: return "A IA não propôs uma correção segura. O texto original foi mantido."
        case .aiCheckFailed: return "O motor de regras não respondeu, e a sugestão da IA não pôde ser conferida. Tente de novo."
        case .aiUnavailable(let host):
            return host.map { "O serviço de IA em \($0) não respondeu como esperado. Tente de novo em instantes." }
                ?? "A IA local está indisponível. Confira se o Ollama está aberto e o modelo instalado. A revisão normal continua funcionando."
        case .aiTimeout(let host):
            return host.map { "O serviço de IA em \($0) demorou demais para responder." }
                ?? "A IA local demorou demais. Tente de novo (o modelo podia estar carregando) ou use um trecho menor."
        case .remoteConsentRequired(let host): return "A IA está configurada para enviar o texto a \(host). Confirme o envio para continuar."
        }
    }
}

/// How the engine says the optional AI is set up; remote means an API service at `host`.
struct AIStatus: Equatable {
    let starting: Bool
    let configured: Bool
    let remote: Bool
    let host: String?
    let model: String?
    let keyMissing: Bool
}

struct RewriteOutcome {
    let text: String
    /// The text went to the API service the user confirmed.
    let remote: Bool
    /// The AI found nothing it could safely improve.
    let unchanged: Bool
}

// The app talks only to the artt engine on this Mac. Text reaches an API service
// solely through the engine, and only with the host the user confirmed.
final class LanguageEngine: NSObject, URLSessionTaskDelegate {
    static let endpoint = URL(string: "http://127.0.0.1:8081/v2/check")!
    static let rewriteEndpoint = URL(string: "http://127.0.0.1:8081/v1/rewrite")!
    static let healthEndpoint = URL(string: "http://127.0.0.1:8081/v1/health")!
    private static let hostPattern = try! NSRegularExpression(pattern: "^(?:[a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?|\\[::1\\])(?::\\d{1,5})?$")
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        // A local model that is still loading can take most of a minute.
        configuration.timeoutIntervalForResource = 80
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.connectionProxyDictionary = [:]
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()
    private var running: URLSessionDataTask?
    private var runningRewrite: URLSessionDataTask?
    private var checkCache: (text: String, language: String, matches: [CheckIssue])?
    private var checkGeneration = 0

    func cancel() { checkGeneration += 1; running?.cancel(); running = nil }
    func cancelRewrite() { runningRewrite?.cancel(); runningRewrite = nil }

    /// host[:port] as the engine reports it, or nil when it does not look like one.
    static func validHost(_ value: Any?) -> String? {
        guard let host = value as? String, host.utf16.count <= 260,
              hostPattern.firstMatch(in: host, range: NSRange(location: 0, length: host.utf16.count)) != nil else { return nil }
        return host
    }

    private static func object(_ data: Data?) -> [String: Any]? {
        guard let data = data, data.count <= 100_000 else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    func reusableMatches(for text: String, language: String) -> [CheckIssue] {
        guard let cached = checkCache, cached.language == language else { return [] }
        return KeptFindings.carryOver(previous: cached.text, current: text, matches: cached.matches).matches
    }

    func aiStatus(completion: @escaping (Result<AIStatus, Error>) -> Void) {
        var request = URLRequest(url: Self.healthEndpoint)
        request.timeoutInterval = 4
        session.dataTask(with: request) { data, response, error in
            let result: Result<AIStatus, Error>
            if error != nil {
                result = .failure(EngineError.unavailable)
            } else if let http = response as? HTTPURLResponse, let health = Self.object(data) {
                if http.statusCode == 503, health["status"] as? String == "starting" {
                    result = .success(AIStatus(starting: true, configured: false, remote: false, host: nil, model: nil, keyMissing: false))
                } else if http.statusCode == 200 {
                    let remote = health["aiRemote"] as? Bool == true
                    let host = remote ? Self.validHost(health["aiHost"]) : nil
                    result = .success(AIStatus(starting: false,
                                               configured: health["aiConfigured"] as? Bool == true && (!remote || host != nil),
                                               remote: remote, host: host, model: health["aiModel"] as? String,
                                               keyMissing: health["aiKeyMissing"] as? Bool == true))
                } else { result = .failure(EngineError.status(http.statusCode)) }
            } else { result = .failure(EngineError.invalidResponse) }
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }

    /// remoteHost is the user's agreement to send this text to that API service; nil keeps it on this Mac.
    func rewrite(_ text: String, language: String, remoteHost: String? = nil, completion: @escaping (Result<RewriteOutcome, Error>) -> Void) {
        cancelRewrite()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { completion(.failure(EngineError.empty)); return }
        guard text.utf16.count <= 4_000 else { completion(.failure(EngineError.aiOversized)); return }
        var request = URLRequest(url: Self.rewriteEndpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 70
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = ["text": text, "language": language == "pt-PT" ? "pt-PT" : "pt-BR"]
        if let host = remoteHost { body["remote"] = true; body["remoteHost"] = host }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        runningRewrite = session.dataTask(with: request) { data, response, error in
            let result: Result<RewriteOutcome, Error>
            if let error = error as NSError? {
                if error.code == NSURLErrorCancelled { return }
                result = .failure(error.code == NSURLErrorTimedOut ? EngineError.aiTimeout(host: remoteHost) : EngineError.unavailable)
            } else if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                result = .failure(Self.rewriteFailure(status: http.statusCode, body: Self.object(data), host: remoteHost))
            } else if let reply = Self.object(data), let rewritten = reply["text"] as? String,
                      !rewritten.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      rewritten.utf16.count <= 4_000 {
                result = .success(RewriteOutcome(text: rewritten, remote: reply["remote"] as? Bool == true,
                                                 unchanged: reply["unchanged"] as? Bool == true || rewritten == text))
            } else {
                result = .failure(EngineError.invalidResponse)
            }
            DispatchQueue.main.async { completion(result) }
        }
        runningRewrite?.resume()
    }

    /// The engine explains a refusal with a code in the body; the status is only a fallback.
    static func rewriteFailure(status: Int, body: [String: Any]?, host: String?) -> EngineError {
        switch body?["error"] as? String {
        case "REMOTE_CONSENT_REQUIRED": return validHost(body?["aiHost"]).map { .remoteConsentRequired(host: $0) } ?? .invalidResponse
        case "UNSAFE_REWRITE": return .aiUnsafeRewrite
        case "AI_KEY_MISSING": return .aiKeyMissing
        case "AI_KEY_REJECTED": return .aiKeyRejected
        case "AI_PROVIDER_LIMIT": return .aiProviderLimit
        case "AI_REQUEST_REJECTED": return .aiRequestRejected
        case "AI_NETWORK": return .aiNetwork
        case "AI_LIMIT": return .aiLimit
        case "SUPERSEDED": return .aiSuperseded
        case "TIMEOUT": return .aiTimeout(host: host)
        case "ENGINE_STARTING": return .starting
        case "ENGINE_UNAVAILABLE": return .aiCheckFailed
        case "AI_UNAVAILABLE": return .aiUnavailable(host: host)
        default: break
        }
        switch status {
        case 503: return .aiUnavailable(host: host)
        case 504: return .aiTimeout(host: host)
        case 429: return .aiLimit
        default: return .status(status)
        }
    }

    func check(_ text: String, language: String, completion: @escaping (Result<[CheckIssue], Error>) -> Void) {
        cancel()
        let generation = checkGeneration
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            completion(.failure(EngineError.empty)); return
        }
        guard text.utf16.count <= 20_000 else {
            completion(.failure(EngineError.oversized)); return
        }
        if let cached = checkCache, cached.text == text, cached.language == language { completion(.success(cached.matches)); return }
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let fields = [("text", text), ("language", language == "pt-PT" ? "pt-PT" : "pt-BR")]
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        request.httpBody = fields.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&").data(using: .utf8)
        running = session.dataTask(with: request) { data, response, error in
            let result: Result<[CheckIssue], Error>
            if let error = error as NSError? {
                if error.code == NSURLErrorCancelled { return }
                result = .failure(EngineError.unavailable)
            } else if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                result = .failure(Self.object(data)?["error"] as? String == "ENGINE_STARTING" ? EngineError.starting : EngineError.status(http.statusCode))
            } else if let data = data, data.count <= 4_000_000,
                      let decoded = try? JSONDecoder().decode(CheckResponse.self, from: data) {
                result = .success(decoded.matches.filter { $0.snippet(in: text) != nil }.sorted { $0.offset < $1.offset })
            } else {
                result = .failure(EngineError.invalidResponse)
            }
            DispatchQueue.main.async {
                guard self.checkGeneration == generation else { return }
                if case .success(let matches) = result { self.checkCache = (text, language, matches) }
                completion(result)
            }
        }
        running?.resume()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        // The engine never redirects; refuse even local redirects.
        completionHandler(nil)
    }
}

final class PersonalDictionary {
    private let key = "artt.personalDictionary"
    private(set) var words: Set<String>
    init() { words = Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }
    static func normalized(_ word: String) -> String {
        word.precomposedStringWithCanonicalMapping.lowercased(with: Locale(identifier: "pt_BR"))
    }
    func contains(_ word: String) -> Bool { words.contains(Self.normalized(word)) }
    func add(_ word: String) {
        let normalized = Self.normalized(word)
        guard !normalized.isEmpty, normalized.utf16.count <= 100,
              normalized.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return }
        words.insert(normalized)
        UserDefaults.standard.set(words.sorted(), forKey: key)
    }
    func clear() { words.removeAll(); UserDefaults.standard.removeObject(forKey: key) }
    func filter(_ matches: [CheckIssue], text: String) -> [CheckIssue] {
        matches.filter { issue in
            guard issue.isSpelling, let word = issue.snippet(in: text) else { return true }
            return !contains(word)
        }
    }
}
