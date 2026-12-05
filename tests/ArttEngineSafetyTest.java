import java.lang.reflect.Method;
import java.util.Set;

/** Deterministic guards for semantic damage independent of model randomness. */
public final class ArttEngineSafetyTest {
    private static final Method SAFE;
    private static final Method REPAIR;
    static {
        try {
            SAFE = ArttEngine.class.getDeclaredMethod("safeRewrite", String.class, String.class, Set.class);
            SAFE.setAccessible(true);
            REPAIR = ArttEngine.class.getDeclaredMethod("repairRewrite", String.class, String.class, Set.class);
            REPAIR.setAccessible(true);
        } catch (Exception error) { throw new ExceptionInInitializerError(error); }
    }

    /** The repaired text must be what is expected and must itself pass the guard. */
    private static void repair(String expected, String source, String candidate, Set<String> licensed)
            throws Exception {
        String actual = (String) REPAIR.invoke(null, source, candidate, licensed);
        if (!expected.equals(actual)) throw new AssertionError(source + " -> " + candidate + " repaired to " + actual);
        expect(true, source, actual, licensed);
    }

    private static void expect(boolean expected, String source, String candidate, Set<String> licensed)
            throws Exception {
        boolean actual = (boolean) SAFE.invoke(null, source, candidate, licensed);
        if (actual != expected) throw new AssertionError(source + " -> " + candidate + " expected " + expected);
    }

    public static void main(String[] args) throws Exception {
        expect(true, "Agora quando eu escrevo aqui será que ele corrige",
                "Agora, quando eu escrevo aqui, será que ele corrige?", Set.of());
        expect(true, "Eu vai para a escola amanha.", "Eu vou para a escola amanhã.", Set.of("vai>vou"));
        expect(false, "Eu vai para a escola amanha.", "Eu vou para a escola amanhã.", Set.of());
        expect(false, "Agora quando eu escrevo aqui será que ele corrige",
                "Agora, quando eu escrevo aqui, ele corrige.", Set.of());
        expect(false, "Eu não quero instalar.", "Eu quero instalar.", Set.of());
        expect(false, "Não, quero instalar.", "Não quero instalar.", Set.of());
        expect(false, "Ele respondeu: não, espere.", "Ele respondeu: não espere.", Set.of());
        expect(false, "Ele respondeu: não espere.", "Ele respondeu: não, espere.", Set.of());
        expect(false, "Instale o Qwen3 4B no Mac de 16 GB.",
                "Instale o Qwen3 8B no Mac de 16 GB.", Set.of());
        expect(false, "Mariana vai amanhã.", "Marina vai amanhã.", Set.of("mariana>marina"));
        expect(false, "O preço é -10%.", "O preço é 10%.", Set.of());
        expect(false, "Eu vou pôr aqui.", "Eu vou por aqui.", Set.of());
        expect(false, "É ele.", "E ele.", Set.of());
        expect(false, "Gosto de café ☕.", "Gosto de café.", Set.of());
        expect(false, "Agora será que funciona? Depois testamos.",
                "Agora será que funciona. Depois testamos?", Set.of());
        expect(false, "Você vai? Depois testamos.",
                "Você vai. Depois testamos?", Set.of());
        expect(true, "Você vai? Depois testamos.",
                "Você vai? Depois testamos.", Set.of());
        expect(true, "Ele alterou o sentido do texto e ainda escreveu errado.",
                "Ele alterou o sentido do texto e ainda escreveu errado.", Set.of());
        expect(false, "a".repeat(4000), "a".repeat(4000) + "?", Set.of());

        // Number agreement is accepted without a LanguageTool suggestion; other word swaps are not.
        expect(true, "Os relatorio que chegou hoje ainda precisa de revisão.",
                "Os relatórios que chegaram hoje ainda precisam de revisão.", Set.of());
        expect(true, "Eles foi embora e a casa ficou vazia.", "Eles foram embora e a casa ficou vazia.", Set.of());
        expect(false, "Ele foi por ali.", "Ele foi porém ali.", Set.of());
        expect(false, "Que dia é hoje?", "Quem dia é hoje?", Set.of());
        expect(false, "O carro chegou.", "A carta chegou.", Set.of());
        expect(false, "Ele chegou cedo.", "Ele chegará cedo.", Set.of());
        expect(false, "Mariana chegou.", "Marianas chegaram.", Set.of());

        // Operators, addresses, markup and line breaks stay exactly as written.
        expect(false, "O valor de x < 10 está certo.", "O valor de x > 10 está certo.", Set.of());
        expect(false, "Custa € 10 hoje.", "Custa $ 10 hoje.", Set.of());
        expect(false, "Escreva para joao@empresa.com hoje.", "Escreva para joão@empresa.com hoje.",
                Set.of("joao>joao"));
        expect(false, "Abra /Users/ana/relatorio.txt agora.", "Abra /Users/ana/relatório.txt agora.",
                Set.of("relatorio>relatorio"));
        expect(false, "Use **negrito** aqui.", "Use negrito aqui.", Set.of());
        expect(false, "Olá\n\ntudo bem", "Olá, tudo bem?", Set.of());
        expect(true, "Olá\n\ntudo bem", "Olá,\n\ntudo bem?", Set.of());

        // One refused edit no longer discards the whole answer: the source comes back there.
        repair("Eu fui no mercado e comprei pão ☕.", "Eu fui no mercado e comprei pao ☕.",
                "Eu fui ao mercado e comprei pão.", Set.of("pao>pao"));
        repair("Pra mim, isso e fácil. Você sabe", "pra mim isso e facil. voce sabe",
                "Para mim, isso é fácil. Você sabe", Set.of("facil>facil"));
        repair("Olá\n\ntudo bem?", "Olá\n\ntudo bem", "Olá, tudo bem?", Set.of());
        repair("Veja joao@empresa.com e o relatório.", "Veja joao@empresa.com e o relatorio.",
                "Veja joão@empresa.com e o relatório.", Set.of("joao>joao", "relatorio>relatorio"));
        repair("Tenho 16 GB e não, não quero mais.", "Tenho 16 GB e não, não quero mais.",
                "Tenho 18 GB e não não, quero mais.", Set.of());
        System.out.println("Conservative rewrite guard: PASS");
    }
}
