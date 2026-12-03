import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import java.lang.reflect.Constructor;
import java.lang.reflect.Method;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;

/** A small Portuguese corpus for the conservative local punctuation supplement. */
public final class ArttEnginePunctuationTest {
    private static final Constructor<?> RESULT;
    private static final Method ENRICH;
    private static final Method PROFILE;
    private static final Method BODY;
    static {
        try {
            Class<?> resultType = Class.forName("ArttEngine$Result");
            RESULT = resultType.getDeclaredConstructor(int.class, byte[].class);
            RESULT.setAccessible(true);
            ENRICH = ArttEngine.class.getDeclaredMethod("enrichCheckResult", byte[].class, resultType);
            ENRICH.setAccessible(true);
            PROFILE = ArttEngine.class.getDeclaredMethod("withDefaultPickyProfile", byte[].class);
            PROFILE.setAccessible(true);
            BODY = resultType.getDeclaredMethod("body");
            BODY.setAccessible(true);
        } catch (Exception error) { throw new ExceptionInInitializerError(error); }
    }

    private static JsonArray check(String language, String text, String existing) throws Exception {
        String form = "language=" + URLEncoder.encode(language, StandardCharsets.UTF_8)
                + "&text=" + URLEncoder.encode(text, StandardCharsets.UTF_8);
        return checkForm(form, existing);
    }

    private static JsonArray checkForm(String form, String existing) throws Exception {
        String response = "{\"matches\":[" + existing + "]}";
        Object upstream = RESULT.newInstance(200, response.getBytes(StandardCharsets.UTF_8));
        Object enriched = ENRICH.invoke(null, form.getBytes(StandardCharsets.UTF_8), upstream);
        byte[] body = (byte[]) BODY.invoke(enriched);
        return JsonParser.parseString(new String(body, StandardCharsets.UTF_8))
                .getAsJsonObject().getAsJsonArray("matches");
    }

    private static void expect(String language, String text, String replacement) throws Exception {
        JsonArray matches = check(language, text, "");
        if (matches.size() != 1) throw new AssertionError(text + ": expected one suggestion, got " + matches.size());
        JsonObject match = matches.get(0).getAsJsonObject();
        int offset = match.get("offset").getAsInt(), length = match.get("length").getAsInt();
        String actual = match.getAsJsonArray("replacements").get(0).getAsJsonObject().get("value").getAsString();
        if (!replacement.equals(actual) || !"PUNCTUATION".equals(match.getAsJsonObject("rule")
                .getAsJsonObject("category").get("id").getAsString()))
            throw new AssertionError(text + ": unexpected suggestion " + match);
        if (offset < 0 || length <= 0 || offset + length > text.length())
            throw new AssertionError(text + ": invalid UTF-16 offset " + offset + ":" + length);
        String applied = text.substring(0, offset) + actual + text.substring(offset + length);
        String expectedText = text.replace(text.substring(offset, offset + length), replacement);
        if (!applied.equals(expectedText)) throw new AssertionError(text + ": replacement range changed surrounding text");
    }

    private static void expectNone(String text) throws Exception {
        for (String language : new String[]{"pt-BR", "pt-PT"})
            if (check(language, text, "").size() != 0) throw new AssertionError(text + ": false positive in " + language);
    }

    private static String profile(String form) throws Exception {
        return new String((byte[]) PROFILE.invoke(null, (Object) form.getBytes(StandardCharsets.UTF_8)),
                StandardCharsets.UTF_8);
    }

    public static void main(String[] args) throws Exception {
        for (String language : new String[]{"pt-BR", "pt-PT"}) {
            expect(language, "Olá tudo bem", "Olá, tudo bem?");
            expect(language, "Oi tudo bem?", "Oi, tudo bem?");
            expect(language, "Olá tudo bem por aí?", "Olá, tudo bem por aí?");
            expect(language, "Olá Maria.", "Olá, Maria.");
            expect(language, "Oi João!", "Oi, João!");
            expect(language, "  Olá tudo bem  ", "Olá, tudo bem?  ");
            expect(language, "🙂\nOlá tudo bem", "Olá, tudo bem?");
        }
        if (check("pt-BR", "🙂\nOlá tudo bem", "").get(0).getAsJsonObject()
                .get("offset").getAsInt() != 3)
            throw new AssertionError("Supplemental offset must count UTF-16 units");
        for (String correctOrAmbiguous : new String[]{
                "Olá, tudo bem?", "Olá! Tudo bem?", "Ele disse olá tudo bem baixinho.",
                "O texto é \"Olá tudo bem\".", "Olá tudo bem organizado.",
                "Quando cheguei ele saiu.", "João chegou Maria saiu.",
                "João, meu irmão, chegou cedo.", "Não, espere.", "Não espere.",
                "Bom dia pessoal", "Bom Dia Brasil", "Olá Maria",
                "```\nOlá tudo bem\n```"}) expectNone(correctOrAmbiguous);
        String overlap = "{\"offset\":0,\"length\":3,\"rule\":{\"id\":\"LT\"}}";
        if (check("pt-BR", "Olá tudo bem", overlap).size() != 1)
            throw new AssertionError("Overlapping LanguageTool suggestion was duplicated");
        String insertion = "{\"offset\":0,\"length\":0,\"rule\":{\"id\":\"LT\"}}";
        if (check("pt-BR", "Olá tudo bem", insertion).size() != 1)
            throw new AssertionError("Overlapping LanguageTool insertion was duplicated");
        String compatible = "{\"offset\":0,\"length\":3,\"replacements\":[{\"value\":\"Olá,\"}],"
                + "\"rule\":{\"id\":\"INTERJECTIONS_PUNTUATION\"}}";
        for (String language : new String[]{"pt-BR", "pt-PT"}) {
            JsonArray merged = check(language, "Olá tudo bem", compatible);
            if (merged.size() != 1 || !"ARTT_GREETING_QUESTION".equals(merged.get(0).getAsJsonObject()
                    .getAsJsonObject("rule").get("id").getAsString())
                    || !"Olá, tudo bem?".equals(merged.get(0).getAsJsonObject()
                    .getAsJsonArray("replacements").get(0).getAsJsonObject().get("value").getAsString()))
                throw new AssertionError("Partial LT interjection should become complete greeting: " + merged);
        }
        String incompatible = compatible.replace("Olá,", "Olá!");
        if (check("pt-BR", "Olá tudo bem", incompatible).size() != 1 || !"INTERJECTIONS_PUNTUATION"
                .equals(check("pt-BR", "Olá tudo bem", incompatible).get(0).getAsJsonObject()
                        .getAsJsonObject("rule").get("id").getAsString()))
            throw new AssertionError("Conflicting interjection must not be replaced");
        String secondOverlap = compatible + "," + overlap;
        if (check("pt-BR", "Olá tudo bem", secondOverlap).size() != 2)
            throw new AssertionError("Additional overlap must block complete greeting");
        for (String option : new String[]{"enabledOnly=true", "disabledCategories=PUNCTUATION",
                "disabledRules=ARTT_GREETING_QUESTION"}) {
            if (checkForm("language=pt-BR&text=Ol%C3%A1+tudo+bem&" + option, "").size() != 0)
                throw new AssertionError("Explicit LanguageTool selection was ignored: " + option);
        }
        String ordinary = "language=pt-BR&text=Voc%C3%AA+chegou+a+testar+a+escrita";
        String enhanced = profile(ordinary);
        if (!enhanced.startsWith(ordinary + "&level=picky&disabledCategories=")
                || !enhanced.contains("REMOVE_PRONOUN") || enhanced.contains("CLARITY")
                || !enhanced.contains("disabledRules=DOUBLE_PUNCTUATION_XML"))
            throw new AssertionError("Default profile did not preserve grammar and filter style");
        for (String option : new String[]{"level=default", "disabledCategories=PUNCTUATION",
                "enabledOnly=true", "motherTongue=en-US", "lev%65l=picky"}) {
            String explicit = ordinary + "&" + option;
            if (!profile(explicit).equals(explicit))
                throw new AssertionError("Explicit LanguageTool option was overwritten: " + option);
        }
        System.out.println("Portuguese punctuation corpus: PASS");
    }
}
