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
        let plan = IncrementalCheckPlan.make(previous: old, current: new, matches: [first, edited, last])
        precondition(!plan.unchanged)
        precondition(plan.end - plan.start < (new as NSString).length)
        precondition(plan.preserved.count == 2)
        precondition(plan.preserved[0].offset == 0)
        precondition(plan.preserved[1].offset == (new as NSString).range(of: "Sétima").location)
        precondition(IncrementalCheckPlan.make(previous: old, current: old, matches: [first]).unchanged)
        precondition(IncrementalCheckPlan.make(previous: "Uma frase", current: "Uma frase nova", matches: []).end == "Uma frase nova".utf16.count)
        let kept = IncrementalCheckPlan.afterApplying(edited, replacement: "👋 texto", to: [first, edited, last])
        precondition(kept.count == 2)
        precondition(kept[0].offset == 0)
        precondition(kept[1].offset == lastOffset + "👋 texto".utf16.count - 4)
        let overlapping = CheckIssue(message: "sobreposta", shortMessage: nil, offset: edited.offset - 4, length: 8, replacements: [], rule: rule)
        precondition(IncrementalCheckPlan.afterApplying(edited, replacement: "", to: [overlapping, edited]).isEmpty)
        print("Incremental check: PASS")
    }
}
