import Foundation

@main
struct IncrementalCheckTest {
    static func main() {
        let old = "Primeira frase. Segunda frase. Terceira frase. Quarta com erro. Quinta frase. Sexta frase. Sétima frase."
        let new = old.replacingOccurrences(of: "Quarta com erro", with: "Quarta com 👋 erro novo")
        let rule = Rule(id: "TEST", description: "Teste", issueType: "grammar", category: nil)
        let first = CheckIssue(message: "primeira", shortMessage: nil, offset: 0, length: 8, replacements: [], rule: rule)
        let lastOffset = (old as NSString).range(of: "Sétima").location
        let last = CheckIssue(message: "última", shortMessage: nil, offset: lastOffset, length: 6, replacements: [], rule: rule)
        let edited = CheckIssue(message: "editada", shortMessage: nil, offset: (old as NSString).range(of: "erro").location, length: 4, replacements: [], rule: rule)

        // Findings away from the edit stay on screen, shifted; the edited sentence waits for the engine.
        let carried = KeptFindings.carryOver(previous: old, current: new, matches: [first, edited, last])
        precondition(!carried.unchanged)
        precondition(carried.matches.count == 2)
        precondition(carried.matches[0].offset == 0)
        precondition(carried.matches[1].offset == (new as NSString).range(of: "Sétima").location)
        let same = KeptFindings.carryOver(previous: old, current: old, matches: [first, edited])
        precondition(same.unchanged && same.matches.count == 2)
        let neighbours = "Uma frase. Outra frase. Mais uma."
        let outra = CheckIssue(message: "vizinha", shortMessage: nil, offset: (neighbours as NSString).range(of: "Mais").location, length: 4, replacements: [], rule: rule)
        precondition(KeptFindings.carryOver(previous: neighbours, current: neighbours.replacingOccurrences(of: "Outra frase", with: "Outra frase alterada"), matches: [outra]).matches.isEmpty)

        let kept = KeptFindings.afterApplying(edited, replacement: "👋 texto", to: [first, edited, last])
        precondition(kept.count == 2)
        precondition(kept[0].offset == 0)
        precondition(kept[1].offset == lastOffset + "👋 texto".utf16.count - 4)
        let overlapping = CheckIssue(message: "sobreposta", shortMessage: nil, offset: edited.offset - 4, length: 8, replacements: [], rule: rule)
        precondition(KeptFindings.afterApplying(edited, replacement: "", to: [overlapping, edited]).isEmpty)

        // "Ignorar" follows the words, not the position.
        precondition(edited.ignoreKey(in: old) == edited.moved(by: 7).ignoreKey(in: "Antes. " + old))
        let insertion = CheckIssue(message: "ponto", shortMessage: nil, offset: (old as NSString).length, length: 0, replacements: [], rule: rule)
        precondition(insertion.ignoreKey(in: old) != first.ignoreKey(in: old))

        // The engine explains a refused rewrite with a code; the host is shown only when it looks like one.
        precondition(LanguageEngine.rewriteFailure(status: 428, body: ["error": "REMOTE_CONSENT_REQUIRED", "aiHost": "api.openai.com"], host: nil) == .remoteConsentRequired(host: "api.openai.com"))
        precondition(LanguageEngine.rewriteFailure(status: 428, body: ["error": "REMOTE_CONSENT_REQUIRED", "aiHost": "https://x/y"], host: nil) == .invalidResponse)
        precondition(LanguageEngine.rewriteFailure(status: 503, body: ["error": "AI_KEY_MISSING"], host: "api.openai.com") == .aiKeyMissing)
        precondition(LanguageEngine.rewriteFailure(status: 503, body: nil, host: nil) == .aiUnavailable(host: nil))
        precondition(LanguageEngine.rewriteFailure(status: 409, body: ["error": "SUPERSEDED"], host: nil) == .aiSuperseded)
        precondition(LanguageEngine.rewriteFailure(status: 503, body: ["error": "ENGINE_STARTING"], host: nil) == .starting)
        precondition(LanguageEngine.validHost("127.0.0.1:1234") == "127.0.0.1:1234")
        precondition(LanguageEngine.validHost("a b") == nil && LanguageEngine.validHost(42) == nil)
        precondition(EngineError.unavailable.engineIsDown && !EngineError.aiKeyMissing.engineIsDown && !EngineError.starting.engineIsDown)
        print("Incremental check: PASS")
    }
}
