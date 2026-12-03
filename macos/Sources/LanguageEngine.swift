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

    func snippet(in text: String) -> String? {
        let ns = text as NSString
        guard offset >= 0, length >= 0, offset <= ns.length,
              length <= ns.length - offset,
              Range(range, in: text) != nil else { return nil }
        return ns.substring(with: range)
    }
}

struct CheckResponse: Decodable { let matches: [CheckIssue] }

struct IncrementalCheckPlan {
    let start: Int
    let end: Int
    let requestStart: Int
    let requestEnd: Int
    let preserved: [CheckIssue]
    let unchanged: Bool

    static func make(previous: String, current: String, matches: [CheckIssue]) -> IncrementalCheckPlan {
        if previous == current { return IncrementalCheckPlan(start: 0, end: 0, requestStart: 0, requestEnd: 0, preserved: matches, unchanged: true) }
        let old = previous as NSString, new = current as NSString
        var prefix = 0
        while prefix < old.length && prefix < new.length && old.character(at: prefix) == new.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < old.length - prefix && suffix < new.length - prefix &&
                old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix) { suffix += 1 }
        let expression = try! NSRegularExpression(pattern: "(?:[.!?]+(?:[ \\t]+|(?=\\n)|$)|\\n+)")
        var boundaries = [0]
        for match in expression.matches(in: current, range: NSRange(location: 0, length: new.length)) {
            let boundary = NSMaxRange(match.range)
            if boundary > boundaries.last! { boundaries.append(boundary) }
        }
        if boundaries.last != new.length { boundaries.append(new.length) }
        let before = boundaries.filter { $0 <= prefix }
        let start = before[max(0, before.count - 2)]
        let requestStart = before[max(0, before.count - 3)]
        let after = boundaries.filter { $0 >= new.length - suffix }
        let end = after[min(1, after.count - 1)]
        let requestEnd = after[min(2, after.count - 1)]
        let delta = new.length - old.length
        let oldEnd = end - delta
        let preserved = matches.compactMap { issue -> CheckIssue? in
            if issue.offset + issue.length < start { return issue }
            if issue.offset <= oldEnd { return nil }
            return CheckIssue(message: issue.message, shortMessage: issue.shortMessage,
                              offset: issue.offset + delta, length: issue.length,
                              replacements: issue.replacements, rule: issue.rule)
        }
        return IncrementalCheckPlan(start: start, end: end, requestStart: requestStart, requestEnd: requestEnd, preserved: preserved, unchanged: false)
    }

    /// After one suggestion is applied the other findings of the last scan stay
    /// valid: drop the applied one (and anything overlapping the replaced range)
    /// and shift what comes after it. The background recheck confirms them later.
    static func afterApplying(_ applied: CheckIssue, replacement: String, to matches: [CheckIssue]) -> [CheckIssue] {
        let end = applied.offset + applied.length
        let delta = replacement.utf16.count - applied.length
        return matches.compactMap { issue -> CheckIssue? in
            if issue.identity == applied.identity { return nil }
            if issue.offset >= end && !(issue.length == 0 && issue.offset == applied.offset) {
                return CheckIssue(message: issue.message, shortMessage: issue.shortMessage,
                                  offset: issue.offset + delta, length: issue.length,
                                  replacements: issue.replacements, rule: issue.rule)
            }
            return issue.offset + issue.length <= applied.offset && issue.offset < applied.offset ? issue : nil
        }
    }
}

enum EngineError: LocalizedError {
    case invalidResponse, status(Int), unavailable, oversized, empty, aiUnavailable, aiBusy, aiTimeout, aiOversized, aiUnsafeRewrite
    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "O motor respondeu em um formato inesperado."
        case .status(let code): return "O motor local retornou HTTP \(code)."
        case .unavailable: return "Motor local indisponível. Execute engine/Instalar-Motor.command e aguarde a inicialização."
        case .oversized: return "Revise trechos com até 20.000 caracteres UTF-16."
        case .empty: return "Digite ou selecione um texto para revisar."
        case .aiUnavailable: return "A IA local está indisponível. Inicie o Ollama e o modelo configurado. A revisão normal continua disponível."
        case .aiBusy: return "A IA local está ocupada. Tente novamente em instantes."
        case .aiTimeout: return "A IA local demorou para responder. Tente novamente."
        case .aiOversized: return "A IA aceita trechos com até 4.000 caracteres UTF-16."
        case .aiUnsafeRewrite: return "A IA não propôs uma correção segura; texto original preservado."
        }
    }
}

// Fixed loopback address: this app never sends text to a hosted service.
final class LanguageEngine: NSObject, URLSessionTaskDelegate {
    static let endpoint = URL(string: "http://127.0.0.1:8081/v2/check")!
    static let rewriteEndpoint = URL(string: "http://127.0.0.1:8081/v1/rewrite")!
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 40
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

    func reusableMatches(for text: String, language: String) -> [CheckIssue] {
        guard let cached = checkCache, cached.language == language else { return [] }
        return IncrementalCheckPlan.make(previous: cached.text, current: text, matches: cached.matches).preserved
    }

    func rewrite(_ text: String, language: String, completion: @escaping (Result<String, Error>) -> Void) {
        cancelRewrite()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { completion(.failure(EngineError.empty)); return }
        guard text.utf16.count <= 4_000 else { completion(.failure(EngineError.aiOversized)); return }
        var request = URLRequest(url: Self.rewriteEndpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["text": text, "language": language == "pt-PT" ? "pt-PT" : "pt-BR"])
        runningRewrite = session.dataTask(with: request) { data, response, error in
            let result: Result<String, Error>
            if let error = error as NSError? {
                if error.code == NSURLErrorCancelled { return }
                result = .failure(error.code == NSURLErrorTimedOut ? EngineError.aiTimeout : EngineError.unavailable)
            } else if let response = response as? HTTPURLResponse, response.statusCode == 503 {
                result = .failure(EngineError.aiUnavailable)
            } else if let response = response as? HTTPURLResponse, response.statusCode == 429 {
                result = .failure(EngineError.aiBusy)
            } else if let response = response as? HTTPURLResponse, response.statusCode == 504 {
                result = .failure(EngineError.aiTimeout)
            } else if let response = response as? HTTPURLResponse, response.statusCode == 422,
                      let data = data,
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      object["error"] as? String == "UNSAFE_REWRITE" {
                result = .failure(EngineError.aiUnsafeRewrite)
            } else if let response = response as? HTTPURLResponse, response.statusCode != 200 {
                result = .failure(EngineError.status(response.statusCode))
            } else if let data = data, data.count <= 100_000,
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let rewritten = object["text"] as? String,
                      !rewritten.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      rewritten.utf16.count <= 4_000 {
                result = .success(rewritten)
            } else {
                result = .failure(EngineError.invalidResponse)
            }
            DispatchQueue.main.async { completion(result) }
        }
        runningRewrite?.resume()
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
        let plan = checkCache.flatMap { $0.language == language ? IncrementalCheckPlan.make(previous: $0.text, current: text, matches: $0.matches) : nil }
        if let plan = plan, plan.unchanged { completion(.success(plan.preserved)); return }
        let requestText: String
        if let plan = plan {
            requestText = (text as NSString).substring(with: NSRange(location: plan.requestStart, length: plan.requestEnd - plan.requestStart))
            if requestText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                checkCache = (text, language, plan.preserved)
                completion(.success(plan.preserved)); return
            }
        } else { requestText = text }
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let fields = [("text", requestText), ("language", language == "pt-PT" ? "pt-PT" : "pt-BR")]
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        request.httpBody = fields.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&").data(using: .utf8)
        running = session.dataTask(with: request) { data, response, error in
            let result: Result<[CheckIssue], Error>
            if let error = error as NSError? {
                if error.code == NSURLErrorCancelled { return }
                result = .failure(EngineError.unavailable)
            } else if let response = response as? HTTPURLResponse, response.statusCode != 200 {
                result = .failure(EngineError.status(response.statusCode))
            } else if let data = data, data.count <= 4_000_000,
                      let decoded = try? JSONDecoder().decode(CheckResponse.self, from: data) {
                let checked = decoded.matches.filter { issue in
                    guard issue.snippet(in: requestText) != nil else { return false }
                    guard let plan = plan else { return true }
                    let offset = issue.offset + plan.requestStart
                    return offset + issue.length >= plan.start && offset <= plan.end
                }
                let merged = (plan?.preserved ?? []) + checked.map { issue in
                    CheckIssue(message: issue.message, shortMessage: issue.shortMessage,
                               offset: issue.offset + (plan?.requestStart ?? 0), length: issue.length,
                               replacements: issue.replacements, rule: issue.rule)
                }
                result = .success(merged.sorted { $0.offset < $1.offset })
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
        // Redirects are not needed for /v2/check; refuse even local redirects.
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
