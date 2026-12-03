import com.google.gson.JsonElement;
import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;

import java.io.IOException;
import java.io.InputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Proxy;
import java.net.ProxySelector;
import java.net.SocketAddress;
import java.net.URI;
import java.net.URLEncoder;
import java.net.URLDecoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.text.Normalizer;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Properties;
import java.util.HashSet;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.Executors;
import java.util.concurrent.Semaphore;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicBoolean;

/** Local artt API: a bounded exact-result cache in front of LanguageTool and optional local rewriting. */
public final class ArttEngine {
    private static final int MAX_REQUEST_BYTES = 256 * 1024;
    private static final int MAX_RESPONSE_BYTES = 4 * 1024 * 1024;
    private static final int MAX_REWRITE_UTF16 = 4000;
    // Keep the useful picky punctuation rules, while suppressing optional tone and
    // brevity advice. CLARITY stays enabled because it also contains default checks.
    private static final String PICKY_STYLE_CATEGORIES = "FORMAL,ACADEMIC,SCIENTIFIC,OBJECTIVE,"
            + "REMOVE_PRONOUN,POSITIVE,SHORTEN_IT,INFORMAL,GENERAL,STYLE,FORMAL_SPEECH_PT_BR,"
            + "FORMAL_SPEECH_PT_PT,ACADEMIC_SCIENTIFIC_PT_PT,REDUNDANCY_PT_PT,SHORTEN_IT_PT_PT";
    private static final URI LT_CHECK = URI.create("http://127.0.0.1:8082/v2/check");
    private static final URI LT_LANGUAGES = URI.create("http://127.0.0.1:8082/v2/languages");
    private static final URI OLLAMA_CHAT = URI.create("http://127.0.0.1:11434/api/chat");
    private static final Pattern WORD = Pattern.compile("[\\p{L}\\p{N}]+(?:['’][\\p{L}]+)?");
    private static final Pattern PROTECTED = Pattern.compile("(?iu)\\b(?:não|nao|nunca|jamais|nem|sem|será|sera|seria|talvez)\\b");
    private static final Pattern GREETING_QUESTION = Pattern.compile(
            "(?ium)^[ \\t]*(olá|oi)[ \\t]+(tudo[ \\t]+bem)(\\??)[ \\t]*$");
    private static final Pattern GREETING_EXTENDED_QUESTION = Pattern.compile(
            "(?ium)^[ \\t]*(olá|oi)[ \\t]+(tudo[ \\t]+bem[ \\t]+por[ \\t]+aí\\?)[ \\t]*$");
    private static final Pattern GREETING_VOCATIVE = Pattern.compile(
            "(?ium)^[ \\t]*(olá|oi)[ \\t]+([\\p{L}]{2,30})([.!?])[ \\t]*$");
    private static final Set<String> SAFE_ACCENTS = Set.of("amanha>amanhã", "voce>você",
            "ja>já", "tambem>também");
    private static final HttpClient CLIENT = HttpClient.newBuilder()
            .connectTimeout(Duration.ofSeconds(2))
            .followRedirects(HttpClient.Redirect.NEVER)
            .proxy(new ProxySelector() {
                public List<Proxy> select(URI uri) { return List.of(Proxy.NO_PROXY); }
                public void connectFailed(URI uri, SocketAddress address, IOException error) { }
            })
            .build();
    private static final ScheduledExecutorService DEADLINES = Executors.newSingleThreadScheduledExecutor(task -> {
        Thread thread = new Thread(task, "artt-http-deadlines");
        thread.setDaemon(true);
        return thread;
    });

    private record Result(int status, byte[] body) {}
    private record CacheEntry(Result result, long expiresAt, int bytes) {}
    private final Path root;
    private final Process languageTool;
    private final Map<String, CacheEntry> cache = new LinkedHashMap<>(128, .75f, true);
    private final ConcurrentHashMap<String, CompletableFuture<Result>> pending = new ConcurrentHashMap<>();
    private final Semaphore rewriteSlot = new Semaphore(1);
    private final AtomicLong hits = new AtomicLong();
    private final AtomicLong misses = new AtomicLong();
    private final AtomicLong shared = new AtomicLong();
    private int cacheBytes;

    private ArttEngine(Path root, Process languageTool) {
        this.root = root;
        this.languageTool = languageTool;
    }

    public static void main(String[] args) throws Exception {
        if (args.length != 3) throw new IllegalArgumentException("Expected engine root, LanguageTool root, and Java binary");
        Path root = Path.of(args[0]);
        Path ltRoot = Path.of(args[1]);
        String javaBinary = args[2];
        Process child = new ProcessBuilder(javaBinary, "-Xms128m", "-Xmx768m",
                "-Djava.awt.headless=true", "-Djava.net.preferIPv4Stack=true",
                "-cp", ltRoot.resolve("languagetool-server.jar").toString(),
                "org.languagetool.server.HTTPServer", "--config", root.resolve("server.properties").toString(),
                "--port", "8082")
                .directory(ltRoot.toFile())
                .redirectOutput(ProcessBuilder.Redirect.appendTo(root.resolve("lt-stdout.log").toFile()))
                .redirectError(ProcessBuilder.Redirect.appendTo(root.resolve("lt-stderr.log").toFile()))
                .start();
        AtomicBoolean closing = new AtomicBoolean(false);
        Runtime.getRuntime().addShutdownHook(new Thread(() -> {
            closing.set(true);
            child.destroy();
            try { if (!child.waitFor(5, java.util.concurrent.TimeUnit.SECONDS)) child.destroyForcibly(); }
            catch (InterruptedException ignored) { Thread.currentThread().interrupt(); child.destroyForcibly(); }
        }));
        // Exiting the wrapper lets launchd restart both processes if the rules engine crashes.
        child.onExit().thenRun(() -> { if (!closing.get()) System.exit(1); });
        ArttEngine engine = new ArttEngine(root, child);
        engine.waitForLanguageTool();
        HttpServer server = HttpServer.create(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), 8081), 0);
        server.createContext("/", engine::handle);
        server.setExecutor(Executors.newFixedThreadPool(8));
        server.start();
        System.out.println("artt engine ready on 127.0.0.1:8081");
    }

    private void waitForLanguageTool() throws Exception {
        for (int i = 0; i < 90; i++) {
            if (!languageTool.isAlive()) throw new IOException("LanguageTool exited before becoming ready");
            try {
                HttpRequest request = HttpRequest.newBuilder(LT_LANGUAGES).timeout(Duration.ofSeconds(1)).GET().build();
                HttpResponse<String> response = CLIENT.send(request, HttpResponse.BodyHandlers.ofString());
                if (response.statusCode() == 200 && response.body().contains("\"pt-BR\"")) return;
            } catch (IOException ignored) { }
            Thread.sleep(500);
        }
        throw new IOException("LanguageTool did not become ready on 127.0.0.1:8082");
    }

    private void handle(HttpExchange exchange) throws IOException {
        try {
            String host = exchange.getRequestHeaders().getFirst("Host");
            String origin = exchange.getRequestHeaders().getFirst("Origin");
            if (!"127.0.0.1:8081".equals(host) ||
                    (origin != null && !origin.matches("chrome-extension://[a-p]{32}"))) {
                send(exchange, error(403, "FORBIDDEN"), null); return;
            }
            String path = exchange.getRequestURI().getPath();
            String method = exchange.getRequestMethod();
            if ("/v2/check".equals(path) && "POST".equals(method)) {
                check(exchange);
            } else if ("/v2/languages".equals(path) && "GET".equals(method)) {
                send(exchange, upstream(LT_LANGUAGES, null, null, 5), null);
            } else if ("/v1/rewrite".equals(path) && "POST".equals(method)) {
                rewrite(exchange);
            } else if ("/v1/health".equals(path) && "GET".equals(method)) {
                JsonObject health = new JsonObject();
                health.addProperty("status", languageTool.isAlive() ? "ok" : "unavailable");
                health.addProperty("cacheHits", hits.get());
                health.addProperty("cacheMisses", misses.get());
                health.addProperty("singleflightShares", shared.get());
                Properties aiSettings = new Properties();
                try (InputStream file = Files.newInputStream(root.resolve("ai.properties"))) {
                    aiSettings.load(file);
                } catch (IOException ignored) { }
                String configuredModel = aiSettings.getProperty("model", "").trim();
                boolean aiConfigured = "true".equals(aiSettings.getProperty("enabled"))
                        && configuredModel.matches("[A-Za-z0-9._:/-]{1,100}")
                        && !configuredModel.toLowerCase(java.util.Locale.ROOT).contains("cloud");
                health.addProperty("aiConfigured", aiConfigured);
                if (aiConfigured) health.addProperty("aiModel", configuredModel);
                send(exchange, json(health, languageTool.isAlive() ? 200 : 503), null);
            } else {
                send(exchange, error(404, "NOT_FOUND"), null);
            }
        } catch (Exception exception) {
            // Request bodies and model responses must never enter local logs.
            send(exchange, error(503, "ENGINE_UNAVAILABLE"), null);
        } finally {
            exchange.close();
        }
    }

    private void check(HttpExchange exchange) throws IOException {
        String type = exchange.getRequestHeaders().getFirst("Content-Type");
        if (type == null || !type.toLowerCase(java.util.Locale.ROOT).startsWith("application/x-www-form-urlencoded")) {
            send(exchange, error(400, "INVALID_REQUEST"), null); return;
        }
        byte[] body = readBounded(exchange.getRequestBody());
        if (body == null || body.length == 0) { send(exchange, error(400, "INVALID_TEXT"), null); return; }
        String key = Base64.getEncoder().encodeToString(body);
        Result cached = cached(key);
        if (cached != null) { hits.incrementAndGet(); send(exchange, cached, "HIT"); return; }
        CompletableFuture<Result> future = new CompletableFuture<>();
        CompletableFuture<Result> existing = pending.putIfAbsent(key, future);
        if (existing != null) {
            shared.incrementAndGet();
            try { send(exchange, existing.get(), "COALESCED"); }
            catch (InterruptedException e) { Thread.currentThread().interrupt(); send(exchange, error(503, "ENGINE_UNAVAILABLE"), null); }
            catch (ExecutionException e) { send(exchange, error(503, "ENGINE_UNAVAILABLE"), null); }
            return;
        }
        misses.incrementAndGet();
        try {
            Result result = enrichCheckResult(body, upstream(LT_CHECK, withDefaultPickyProfile(body), type, 35));
            if (result.status == 200 && result.body.length <= 512 * 1024 && completeResult(result.body)) remember(key, result);
            future.complete(result);
            send(exchange, result, "MISS");
        } finally {
            future.complete(error(503, "ENGINE_UNAVAILABLE"));
            pending.remove(key, future);
        }
    }

    private boolean completeResult(byte[] body) {
        try {
            JsonObject result = JsonParser.parseString(new String(body, StandardCharsets.UTF_8)).getAsJsonObject();
            return result.has("matches") && result.get("matches").isJsonArray()
                    && (!result.has("warnings") || !result.getAsJsonObject("warnings").has("incompleteResults")
                        || !result.getAsJsonObject("warnings").get("incompleteResults").getAsBoolean());
        } catch (Exception ignored) { return false; }
    }

    /** Respect callers that explicitly choose LanguageTool rules or checking level. */
    private static byte[] withDefaultPickyProfile(byte[] body) {
        try {
            boolean textSeen = false, languageSeen = false;
            for (String field : new String(body, StandardCharsets.UTF_8).split("&", -1)) {
                int equals = field.indexOf('=');
                if (equals < 0) return body;
                String key = URLDecoder.decode(field.substring(0, equals), StandardCharsets.UTF_8);
                if ("text".equals(key)) {
                    if (textSeen) return body;
                    textSeen = true;
                } else if ("language".equals(key)) {
                    if (languageSeen) return body;
                    languageSeen = true;
                } else return body;
            }
            if (!textSeen || !languageSeen) return body;
            String profile = "&level=picky&disabledCategories="
                    + URLEncoder.encode(PICKY_STYLE_CATEGORIES, StandardCharsets.UTF_8)
                    + "&disabledRules=DOUBLE_PUNCTUATION_XML";
            byte[] appended = profile.getBytes(StandardCharsets.UTF_8);
            byte[] combined = java.util.Arrays.copyOf(body, body.length + appended.length);
            System.arraycopy(appended, 0, combined, body.length, appended.length);
            return combined;
        } catch (Exception ignored) { return body; }
    }

    /** Add only punctuation suggestions that are unambiguous without sentence parsing. */
    private static Result enrichCheckResult(byte[] requestBody, Result result) {
        if (result.status != 200) return result;
        String text = null, language = null;
        try {
            String form = new String(requestBody, StandardCharsets.UTF_8);
            for (String field : form.split("&", -1)) {
                int equals = field.indexOf('=');
                if (equals < 0) continue;
                String key = URLDecoder.decode(field.substring(0, equals), StandardCharsets.UTF_8);
                // Explicit LanguageTool options own the rule selection for this request.
                if (!"text".equals(key) && !"language".equals(key)) return result;
                String value = URLDecoder.decode(field.substring(equals + 1), StandardCharsets.UTF_8);
                if ("text".equals(key)) {
                    if (text != null) return result;
                    text = value;
                } else {
                    if (language != null) return result;
                    language = value;
                }
            }
            if (text == null || text.length() > 20_000 || text.contains("```")
                    || !("pt-BR".equals(language) || "pt-PT".equals(language)))
                return result;
            if (!GREETING_QUESTION.matcher(text).find()
                    && !GREETING_EXTENDED_QUESTION.matcher(text).find()
                    && !GREETING_VOCATIVE.matcher(text).find()) return result;
            JsonObject document = JsonParser.parseString(new String(result.body, StandardCharsets.UTF_8)).getAsJsonObject();
            JsonArray matches = document.getAsJsonArray("matches");
            if (matches == null || (document.has("warnings") && document.getAsJsonObject("warnings")
                    .has("incompleteResults") && document.getAsJsonObject("warnings")
                    .get("incompleteResults").getAsBoolean())) return result;
            int additions = 0;
            Matcher greeting = GREETING_QUESTION.matcher(text);
            while (greeting.find() && additions < 64) {
                int start = greeting.start(1);
                String original = text.substring(start, greeting.end());
                String replacement = greeting.group(1) + ", " + greeting.group(2) + "?"
                        + text.substring(greeting.end(3), greeting.end());
                if (addPunctuationMatch(matches, start, original, replacement, greeting.group(1),
                        "ARTT_GREETING_QUESTION", "Pontue a saudação e a pergunta.")) additions++;
            }
            greeting = GREETING_EXTENDED_QUESTION.matcher(text);
            while (greeting.find() && additions < 64) {
                int start = greeting.start(1);
                String original = text.substring(start, greeting.end());
                String replacement = greeting.group(1) + ", " + greeting.group(2)
                        + text.substring(greeting.end(2), greeting.end());
                if (addPunctuationMatch(matches, start, original, replacement, greeting.group(1),
                        "ARTT_GREETING_COMMA", "Separe a saudação com vírgula.")) additions++;
            }
            greeting = GREETING_VOCATIVE.matcher(text);
            while (greeting.find() && additions < 64) {
                if (!Character.isUpperCase(greeting.group(2).codePointAt(0))) continue;
                int start = greeting.start(1);
                String original = text.substring(start, greeting.end());
                String replacement = greeting.group(1) + ", " + greeting.group(2) + greeting.group(3)
                        + text.substring(greeting.end(3), greeting.end());
                if (addPunctuationMatch(matches, start, original, replacement, greeting.group(1),
                        "ARTT_GREETING_VOCATIVE", "Separe o vocativo da saudação com vírgula.")) additions++;
            }
            if (additions == 0) return result;
            JsonArray sorted = new JsonArray();
            List<JsonElement> ordered = new ArrayList<>();
            matches.forEach(ordered::add);
            ordered.sort((left, right) -> Integer.compare(left.getAsJsonObject().get("offset").getAsInt(),
                    right.getAsJsonObject().get("offset").getAsInt()));
            ordered.forEach(sorted::add);
            document.add("matches", sorted);
            byte[] enriched = document.toString().getBytes(StandardCharsets.UTF_8);
            return enriched.length <= MAX_RESPONSE_BYTES ? new Result(result.status, enriched) : result;
        } catch (Exception ignored) {
            return result;
        }
    }

    private static boolean addPunctuationMatch(JsonArray matches, int offset, String original,
                                               String replacement, String salutation, String id, String message) {
        if (original.equals(replacement)) return false;
        int end = offset + original.length();
        int compatibleInterjection = -1;
        for (int index = 0; index < matches.size(); index++) {
            JsonObject match = matches.get(index).getAsJsonObject();
            int existingStart = match.get("offset").getAsInt();
            int existingEnd = existingStart + match.get("length").getAsInt();
            if (offset < existingEnd && existingStart < end
                    || existingStart == existingEnd && existingStart >= offset && existingStart <= end) {
                // LT's picky interjection hint only punctuates the first word. Replace it
                // with the complete, stricter greeting suggestion when both agree on the comma.
                JsonObject rule = match.has("rule") && match.get("rule").isJsonObject()
                        ? match.getAsJsonObject("rule") : null;
                boolean sameSalutation = existingStart == offset && existingEnd == offset + salutation.length();
                boolean agreesOnComma = false;
                JsonArray suggestions = match.has("replacements") && match.get("replacements").isJsonArray()
                        ? match.getAsJsonArray("replacements") : null;
                if (suggestions != null) for (JsonElement suggestion : suggestions) {
                    if (suggestion.isJsonObject() && suggestion.getAsJsonObject().has("value")
                            && (salutation + ",").equals(suggestion.getAsJsonObject().get("value").getAsString())) {
                        agreesOnComma = true; break;
                    }
                }
                if (sameSalutation && agreesOnComma && rule != null && rule.has("id")
                        && "INTERJECTIONS_PUNTUATION".equals(rule.get("id").getAsString())
                        && compatibleInterjection < 0) compatibleInterjection = index;
                else return false;
            }
        }
        JsonObject match = new JsonObject();
        match.addProperty("message", message);
        match.addProperty("shortMessage", "Pontuação da saudação");
        match.addProperty("offset", offset);
        match.addProperty("length", original.length());
        JsonArray replacements = new JsonArray();
        JsonObject suggested = new JsonObject(); suggested.addProperty("value", replacement); replacements.add(suggested);
        match.add("replacements", replacements);
        JsonObject context = new JsonObject();
        context.addProperty("text", original); context.addProperty("offset", 0);
        context.addProperty("length", original.length()); match.add("context", context);
        match.addProperty("sentence", original);
        JsonObject type = new JsonObject(); type.addProperty("typeName", "Other"); match.add("type", type);
        JsonObject category = new JsonObject();
        category.addProperty("id", "PUNCTUATION"); category.addProperty("name", "Pontuação");
        JsonObject rule = new JsonObject();
        rule.addProperty("id", id); rule.addProperty("description", "Pontuação de saudações");
        rule.addProperty("issueType", "typographical"); rule.add("category", category);
        match.add("rule", rule);
        if (compatibleInterjection >= 0) matches.remove(compatibleInterjection);
        matches.add(match);
        return true;
    }

    private synchronized Result cached(String key) {
        CacheEntry entry = cache.get(key);
        if (entry == null) return null;
        if (System.currentTimeMillis() >= entry.expiresAt) {
            cache.remove(key); cacheBytes -= entry.bytes; return null;
        }
        return entry.result;
    }

    private synchronized void remember(String key, Result result) {
        int bytes = key.length() + result.body.length;
        if (bytes > MAX_RESPONSE_BYTES) return;
        CacheEntry old = cache.put(key, new CacheEntry(result, System.currentTimeMillis() + 60_000, bytes));
        if (old != null) cacheBytes -= old.bytes;
        cacheBytes += bytes;
        while (cache.size() > 128 || cacheBytes > MAX_RESPONSE_BYTES) {
            String oldest = cache.keySet().iterator().next();
            cacheBytes -= cache.remove(oldest).bytes;
        }
    }

    private void rewrite(HttpExchange exchange) throws IOException {
        String type = exchange.getRequestHeaders().getFirst("Content-Type");
        if (type == null || !type.toLowerCase(java.util.Locale.ROOT).startsWith("application/json")) {
            send(exchange, error(400, "INVALID_REQUEST"), null); return;
        }
        byte[] body = readBounded(exchange.getRequestBody());
        if (body == null) { send(exchange, error(400, "INVALID_TEXT"), null); return; }
        JsonObject input;
        try { input = JsonParser.parseString(new String(body, StandardCharsets.UTF_8)).getAsJsonObject(); }
        catch (Exception ignored) { send(exchange, error(400, "INVALID_REQUEST"), null); return; }
        String text = stringField(input, "text");
        String language = stringField(input, "language");
        if (text == null || text.isBlank() || text.length() > MAX_REWRITE_UTF16) {
            send(exchange, error(400, "INVALID_TEXT"), null); return;
        }
        if (!"pt-BR".equals(language) && !"pt-PT".equals(language)) {
            send(exchange, error(400, "INVALID_LANGUAGE"), null); return;
        }
        Properties settings = new Properties();
        try (InputStream file = Files.newInputStream(root.resolve("ai.properties"))) { settings.load(file); }
        catch (IOException ignored) { send(exchange, error(503, "AI_UNAVAILABLE"), null); return; }
        String model = settings.getProperty("model", "").trim();
        if (!"true".equals(settings.getProperty("enabled")) || !model.matches("[A-Za-z0-9._:/-]{1,100}")
                || model.toLowerCase(java.util.Locale.ROOT).contains("cloud") || !localModelAvailable(model)) {
            send(exchange, error(503, "AI_UNAVAILABLE"), null); return;
        }
        if (!rewriteSlot.tryAcquire()) { send(exchange, error(429, "BUSY"), null); return; }
        try {
            JsonObject originalCheck = languageToolCheck(text, language);
            if (originalCheck == null) { send(exchange, error(503, "ENGINE_UNAVAILABLE"), null); return; }
            Set<String> licensedEdits = licensedEdits(text, originalCheck);
            JsonObject payload = new JsonObject();
            payload.addProperty("model", model);
            payload.addProperty("stream", false);
            payload.addProperty("think", false);
            payload.addProperty("keep_alive", "5m");
            JsonObject options = new JsonObject();
            options.addProperty("num_ctx", text.length() > 1500 ? 8192 : 4096);
            options.addProperty("num_predict", Math.min(2048, Math.max(160, text.length() / 2 + 64)));
            options.addProperty("temperature", 0.0);
            payload.add("options", options);
            JsonObject schema = new JsonObject();
            schema.addProperty("type", "object");
            JsonObject properties = new JsonObject();
            JsonObject textProperty = new JsonObject(); textProperty.addProperty("type", "string");
            properties.add("text", textProperty);
            schema.add("properties", properties);
            com.google.gson.JsonArray required = new com.google.gson.JsonArray(); required.add("text");
            schema.add("required", required);
            payload.add("format", schema);
            com.google.gson.JsonArray messages = new com.google.gson.JsonArray();
            JsonObject system = new JsonObject(); system.addProperty("role", "system");
            system.addProperty("content", "Revise ortografia, concordância, regência, crase e pontuação em "
                    + ("pt-PT".equals(language) ? "português de Portugal" : "português do Brasil")
                    + ". Faça apenas as correções necessárias. Preserve sentido, perguntas, negações, "
                    + "nomes, números e símbolos. Não mude a posição de vírgulas junto a 'não'. Exemplo: "
                    + "\"agora quando eu escrevo auqi sera que ele corrige\" -> "
                    + "\"Agora, quando eu escrevo aqui, será que ele corrige?\". "
                    + "Retorne apenas JSON {\"text\":\"...\"}.");
            JsonObject user = new JsonObject(); user.addProperty("role", "user"); user.addProperty("content", text);
            messages.add(system); messages.add(user); payload.add("messages", messages);
            HttpRequest request = HttpRequest.newBuilder(OLLAMA_CHAT).timeout(Duration.ofSeconds(17))
                    .header("Content-Type", "application/json").POST(HttpRequest.BodyPublishers.ofString(payload.toString())).build();
            long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(17);
            HttpResponse<InputStream> response = CLIENT.send(request, HttpResponse.BodyHandlers.ofInputStream());
            byte[] responseBody = readBounded(response.body(), MAX_RESPONSE_BYTES, deadline);
            if (response.statusCode() != 200 || responseBody == null) {
                send(exchange, error(503, "AI_UNAVAILABLE"), null); return;
            }
            JsonObject output = JsonParser.parseString(new String(responseBody, StandardCharsets.UTF_8)).getAsJsonObject();
            if (!output.has("done") || !output.get("done").getAsBoolean()
                    || !"stop".equals(stringField(output, "done_reason"))) {
                send(exchange, error(503, "AI_UNAVAILABLE"), null); return;
            }
            String modelResponse = stringField(output.getAsJsonObject("message"), "content");
            if (modelResponse == null) { send(exchange, error(503, "AI_UNAVAILABLE"), null); return; }
            JsonObject generated = JsonParser.parseString(modelResponse).getAsJsonObject();
            String rewritten = stringField(generated, "text");
            if (rewritten == null || rewritten.isBlank()) {
                send(exchange, error(503, "AI_UNAVAILABLE"), null); return;
            }
            rewritten = rewritten.trim();
            if (rewritten.length() > MAX_REWRITE_UTF16
                    || !safeRewrite(text, rewritten, licensedEdits)
                    || !noNewLanguageToolErrors(text, rewritten, language, originalCheck)) {
                send(exchange, error(422, "UNSAFE_REWRITE"), null); return;
            }
            JsonObject answer = new JsonObject(); answer.addProperty("text", rewritten);
            send(exchange, json(answer, 200), null);
        } catch (java.net.http.HttpTimeoutException timeout) {
            send(exchange, error(504, "TIMEOUT"), null);
        } catch (Exception exception) {
            send(exchange, error(503, "AI_UNAVAILABLE"), null);
        } finally { rewriteSlot.release(); }
    }

    private static String stringField(JsonObject object, String name) {
        try {
            JsonElement value = object.get(name);
            return value != null && value.isJsonPrimitive() && value.getAsJsonPrimitive().isString() ? value.getAsString() : null;
        } catch (Exception ignored) { return null; }
    }

    /** Reject broad rewrites before any suggestion can reach a text field. This is deliberately conservative. */
    private static boolean safeRewrite(String source, String candidate, Set<String> licensedEdits) {
        if (candidate.length() > MAX_REWRITE_UTF16) return false;
        if (source.equals(candidate)) return true;
        if (candidate.length() > source.length() * 1.35 + 12) return false;
        if (!source.codePoints().filter(cp -> cp > 0xFFFF || Character.getType(cp) == Character.OTHER_SYMBOL)
                .boxed().toList().equals(candidate.codePoints()
                .filter(cp -> cp > 0xFFFF || Character.getType(cp) == Character.OTHER_SYMBOL)
                .boxed().toList())) return false;
        List<String> before = words(source);
        List<String> after = words(candidate);
        if (before.isEmpty() || after.isEmpty() || after.size() > before.size() + 1) return false;
        List<Integer> sourceQuestions = questionAnchors(source);
        List<Integer> candidateQuestions = questionAnchors(candidate);
        if (!sourceQuestions.isEmpty() && !sourceQuestions.equals(candidateQuestions)) return false;
        if (Pattern.compile("(?iu)\\bser[aá]\\s+que\\b").matcher(source).find()
                && !implicitQuestionsPreserved(candidate)) return false;
        if (!negationCommas(source).equals(negationCommas(candidate))) return false;
        if (!protectedWords(source).equals(protectedWords(candidate))) return false;
        String numbers = "(?<![\\p{L}\\p{N}])[+\\-−]?(?:R\\$\\s*)?\\d+(?:[.,]\\d+)*(?:%)?";
        if (!exactWords(source, numbers).equals(exactWords(candidate, numbers))) return false;
        List<String> candidateWords = words(candidate);
        for (String name : names(source)) {
            if (name.substring(1).codePoints().anyMatch(Character::isUpperCase)) {
                if (!candidateWords.contains(name)) return false;
            } else if (candidateWords.stream().noneMatch(word -> normalized(word).equals(normalized(name)))) {
                return false;
            }
        }
        int changed = 0;
        int i = 0, j = 0;
        for (; i < before.size() && j < after.size();) {
            String left = normalized(before.get(i));
            String right = normalized(after.get(j));
            if (left.equals(right)) {
                String exactFrom = before.get(i).toLowerCase(Locale.ROOT);
                String exactTo = after.get(j).toLowerCase(Locale.ROOT);
                if (!exactFrom.equals(exactTo)
                        && !licensedEdits.contains(left + ">" + right)
                        && !SAFE_ACCENTS.contains(exactFrom + ">" + exactTo)) return false;
                i++; j++; continue;
            }
            // A missing space may be restored: "escrevoaqui" -> "escrevo aqui".
            if (j + 1 < after.size() && near(left, right + normalized(after.get(j + 1)), 2)) {
                if (!licensedEdits.contains(left + ">" + right + normalized(after.get(j + 1)))) return false;
                changed++; i++; j += 2; continue;
            }
            if (!near(left, right, left.length() <= 4 ? 2 : 2)) return false;
            if (!licensedEdits.contains(left + ">" + right)) return false;
            changed++; i++; j++;
        }
        if (i != before.size() || j != after.size()
                || changed > Math.max(2, (before.size() + 3) / 4)) return false;
        return true;
    }

    private static boolean implicitQuestionsPreserved(String candidate) {
        Matcher matcher = Pattern.compile("(?iu)\\bser[aá]\\s+que\\b").matcher(candidate);
        if (!matcher.find()) return false;
        do {
            int question = candidate.indexOf('?', matcher.end());
            int statement = candidate.indexOf('.', matcher.end());
            int exclamation = candidate.indexOf('!', matcher.end());
            if (question < 0 || (statement >= 0 && statement < question)
                    || (exclamation >= 0 && exclamation < question)) return false;
        } while (matcher.find());
        return true;
    }

    /** Keep explicit questions attached to the same words, even across multiple sentences. */
    private static List<Integer> questionAnchors(String text) {
        List<Integer> anchors = new ArrayList<>();
        int wordsBefore = 0;
        Matcher matcher = WORD.matcher(text);
        int nextWord = matcher.find() ? matcher.start() : text.length();
        for (int position = 0; position < text.length(); position++) {
            while (nextWord <= position) {
                wordsBefore++;
                nextWord = matcher.find() ? matcher.start() : text.length() + 1;
            }
            if (text.charAt(position) == '?') anchors.add(wordsBefore);
        }
        return anchors;
    }

    private static List<String> words(String text) {
        List<String> result = new ArrayList<>();
        Matcher matcher = WORD.matcher(text);
        while (matcher.find()) result.add(matcher.group());
        return result;
    }

    private static String normalized(String word) {
        return Normalizer.normalize(word.toLowerCase(Locale.ROOT), Normalizer.Form.NFD)
                .replaceAll("\\p{M}+", "");
    }

    private static boolean near(String left, String right, int max) {
        if (left.isEmpty() || right.isEmpty() || left.charAt(0) != right.charAt(0)
                || Math.abs(left.length() - right.length()) > max) return false;
        int[] previous = new int[right.length() + 1];
        for (int j = 0; j <= right.length(); j++) previous[j] = j;
        for (int i = 1; i <= left.length(); i++) {
            int[] current = new int[right.length() + 1]; current[0] = i;
            for (int j = 1; j <= right.length(); j++)
                current[j] = Math.min(Math.min(current[j - 1] + 1, previous[j] + 1),
                        previous[j - 1] + (left.charAt(i - 1) == right.charAt(j - 1) ? 0 : 1));
            previous = current;
        }
        return previous[right.length()] <= max;
    }

    private static List<String> protectedWords(String text) {
        List<String> result = new ArrayList<>();
        Matcher matcher = PROTECTED.matcher(text);
        while (matcher.find()) result.add(normalized(matcher.group()));
        return result;
    }

    private static List<Boolean> negationCommas(String text) {
        List<Boolean> commas = new ArrayList<>();
        Matcher matcher = Pattern.compile("(?iu)\\bn[aã]o\\b[ \\t]*(,?)").matcher(text);
        while (matcher.find()) commas.add(!matcher.group(1).isEmpty());
        return commas;
    }

    private static List<String> exactWords(String text, String expression) {
        List<String> result = new ArrayList<>();
        Matcher matcher = Pattern.compile(expression).matcher(text);
        while (matcher.find()) result.add(matcher.group());
        return result;
    }

    private static List<String> names(String text) {
        List<String> result = new ArrayList<>();
        Matcher matcher = WORD.matcher(text);
        while (matcher.find()) {
            String word = matcher.group();
            if (word.length() > 2 && Character.isUpperCase(word.codePointAt(0))
                    || word.length() > 1 && (word.substring(1).codePoints().anyMatch(Character::isUpperCase)
                    || word.equals(word.toUpperCase(Locale.ROOT)) && word.codePoints().anyMatch(Character::isLetter)))
                result.add(word);
        }
        return result;
    }

    private static boolean noNewLanguageToolErrors(String source, String candidate, String language,
                                                   JsonObject originalCheck) {
        if (source.equals(candidate)) return !hasObjectiveErrors(originalCheck);
        JsonObject proposed = languageToolCheck(candidate, language);
        if (proposed == null) return false;
        Map<String, Integer> old = matchFingerprints(source, originalCheck);
        Map<String, Integer> newer = matchFingerprints(candidate, proposed);
        for (Map.Entry<String, Integer> entry : newer.entrySet())
            if (entry.getValue() > old.getOrDefault(entry.getKey(), 0)) return false;
        if (hasObjectiveErrors(proposed)) return false;
        return true;
    }

    private static boolean hasObjectiveErrors(JsonObject check) {
        for (JsonElement item : check.getAsJsonArray("matches")) {
            try {
                JsonObject match = item.getAsJsonObject();
                String type = stringField(match.getAsJsonObject("rule"), "issueType");
                if (("misspelling".equals(type) || "grammar".equals(type))
                        && match.has("replacements") && match.getAsJsonArray("replacements").size() > 0)
                    return true;
            } catch (Exception ignored) { }
        }
        return false;
    }

    private static JsonObject languageToolCheck(String text, String language) {
        String form = "language=" + URLEncoder.encode(language, StandardCharsets.UTF_8)
                + "&text=" + URLEncoder.encode(text, StandardCharsets.UTF_8);
        Result result = upstream(LT_CHECK, withDefaultPickyProfile(form.getBytes(StandardCharsets.UTF_8)),
                "application/x-www-form-urlencoded", 4);
        if (result.status != 200) return null;
        try {
            JsonObject parsed = JsonParser.parseString(new String(result.body, StandardCharsets.UTF_8)).getAsJsonObject();
            if (parsed.has("warnings") && parsed.getAsJsonObject("warnings").has("incompleteResults")
                    && parsed.getAsJsonObject("warnings").get("incompleteResults").getAsBoolean()) return null;
            return parsed.has("matches") && parsed.get("matches").isJsonArray() ? parsed : null;
        } catch (Exception ignored) { return null; }
    }

    private static Set<String> licensedEdits(String source, JsonObject check) {
        Set<String> edits = new HashSet<>();
        for (JsonElement item : check.getAsJsonArray("matches")) {
            try {
                JsonObject match = item.getAsJsonObject();
                int start = match.get("offset").getAsInt(), length = match.get("length").getAsInt();
                if (start < 0 || length < 0 || start + length > source.length()) continue;
                List<String> original = words(source.substring(start, start + length));
                if (original.isEmpty()) continue;
                for (JsonElement replacement : match.getAsJsonArray("replacements")) {
                    List<String> suggested = words(stringField(replacement.getAsJsonObject(), "value"));
                    if (original.size() == suggested.size()) {
                        for (int k = 0; k < original.size(); k++)
                            edits.add(normalized(original.get(k)) + ">" + normalized(suggested.get(k)));
                    } else if (original.size() == 1 && suggested.size() == 2) {
                        edits.add(normalized(original.get(0)) + ">"
                                + normalized(suggested.get(0)) + normalized(suggested.get(1)));
                    }
                }
            } catch (Exception ignored) { }
        }
        return edits;
    }

    private static Map<String, Integer> matchFingerprints(String source, JsonObject check) {
        Map<String, Integer> fingerprints = new LinkedHashMap<>();
        for (JsonElement item : check.getAsJsonArray("matches")) {
            try {
                JsonObject match = item.getAsJsonObject();
                int start = match.get("offset").getAsInt(), length = match.get("length").getAsInt();
                if (start < 0 || length < 0 || start + length > source.length()) continue;
                String rule = stringField(match.getAsJsonObject("rule"), "id");
                if (rule == null) continue;
                String fragment = normalized(source.substring(start, start + length));
                String fingerprint = rule + "|" + fragment;
                fingerprints.merge(fingerprint, 1, Integer::sum);
            } catch (Exception ignored) { }
        }
        return fingerprints;
    }

    private static boolean localModelAvailable(String model) {
        try {
            HttpRequest request = HttpRequest.newBuilder(URI.create("http://127.0.0.1:11434/api/tags"))
                    .timeout(Duration.ofSeconds(2)).GET().build();
            HttpResponse<InputStream> response = CLIENT.send(request, HttpResponse.BodyHandlers.ofInputStream());
            byte[] body = readBounded(response.body(), 1024 * 1024, System.nanoTime() + TimeUnit.SECONDS.toNanos(2));
            if (response.statusCode() != 200 || body == null) return false;
            JsonObject tags = JsonParser.parseString(new String(body, StandardCharsets.UTF_8)).getAsJsonObject();
            for (JsonElement item : tags.getAsJsonArray("models")) {
                JsonObject entry = item.getAsJsonObject();
                if (model.equals(stringField(entry, "name")) && entry.get("size").getAsLong() > 0
                        && stringField(entry, "remote_model") == null
                        && stringField(entry, "remote_host") == null) return true;
            }
        } catch (Exception ignored) { }
        return false;
    }

    private static byte[] readBounded(InputStream stream) throws IOException {
        return readBounded(stream, MAX_REQUEST_BYTES);
    }

    private static byte[] readBounded(InputStream stream, int maxBytes) throws IOException {
        try (stream) {
            byte[] bytes = stream.readNBytes(maxBytes + 1);
            return bytes.length <= maxBytes ? bytes : null;
        }
    }

    private static byte[] readBounded(InputStream stream, int maxBytes, long deadlineNanos) throws IOException {
        long remaining = deadlineNanos - System.nanoTime();
        if (remaining <= 0) { stream.close(); throw new java.net.http.HttpTimeoutException("Upstream deadline exceeded"); }
        AtomicBoolean expired = new AtomicBoolean(false);
        ScheduledFuture<?> cutoff = DEADLINES.schedule(() -> {
            expired.set(true);
            try { stream.close(); } catch (IOException ignored) { }
        }, remaining, TimeUnit.NANOSECONDS);
        try {
            byte[] result = readBounded(stream, maxBytes);
            if (expired.get()) throw new java.net.http.HttpTimeoutException("Upstream deadline exceeded");
            return result;
        } catch (IOException error) {
            if (expired.get()) throw new java.net.http.HttpTimeoutException("Upstream deadline exceeded");
            throw error;
        }
        finally { cutoff.cancel(false); }
    }

    private static Result upstream(URI uri, byte[] body, String contentType, int timeoutSeconds) {
        try {
            HttpRequest.Builder request = HttpRequest.newBuilder(uri).timeout(Duration.ofSeconds(timeoutSeconds));
            if (body == null) request.GET();
            else request.header("Content-Type", contentType).POST(HttpRequest.BodyPublishers.ofByteArray(body));
            long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(timeoutSeconds);
            HttpResponse<InputStream> response = CLIENT.send(request.build(), HttpResponse.BodyHandlers.ofInputStream());
            byte[] responseBody = readBounded(response.body(), MAX_RESPONSE_BYTES, deadline);
            if (responseBody == null) return error(502, "INVALID_RESPONSE");
            return new Result(response.statusCode(), responseBody);
        } catch (Exception ignored) { return error(503, "ENGINE_UNAVAILABLE"); }
    }

    private static Result json(JsonObject object, int status) {
        return new Result(status, object.toString().getBytes(StandardCharsets.UTF_8));
    }

    private static Result error(int status, String code) {
        JsonObject object = new JsonObject(); object.addProperty("error", code);
        return json(object, status);
    }

    private static void send(HttpExchange exchange, Result result, String cacheStatus) throws IOException {
        exchange.getResponseHeaders().set("Content-Type", "application/json; charset=utf-8");
        exchange.getResponseHeaders().set("Cache-Control", "no-store");
        if (cacheStatus != null) exchange.getResponseHeaders().set("X-Artt-Cache", cacheStatus);
        exchange.sendResponseHeaders(result.status, result.body.length);
        exchange.getResponseBody().write(result.body);
    }
}
