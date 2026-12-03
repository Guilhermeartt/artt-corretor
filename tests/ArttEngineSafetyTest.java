import java.lang.reflect.Method;
import java.util.Set;

/** Deterministic guards for semantic damage independent of model randomness. */
public final class ArttEngineSafetyTest {
    private static final Method SAFE;
    static {
        try {
            SAFE = ArttEngine.class.getDeclaredMethod("safeRewrite", String.class, String.class, Set.class);
            SAFE.setAccessible(true);
        } catch (Exception error) { throw new ExceptionInInitializerError(error); }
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
        System.out.println("Conservative rewrite guard: PASS");
    }
}
