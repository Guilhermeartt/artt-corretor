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
    // The public port only changes for a second, isolated instance used by the tests.
    private static final int PORT = port("artt.port", 8081);
    // LanguageTool's own HTTP server has no Host/Origin guard, so it gets a random loopback
    // port on every start: a web page cannot know where to find it.
    private static final int LT_PORT = freePort();
    private static final String SELF_HOST = "127.0.0.1:" + PORT;
    private static final URI LT_CHECK = URI.create("http://127.0.0.1:" + LT_PORT + "/v2/check");
    private static final URI LT_LANGUAGES = URI.create("http://127.0.0.1:" + LT_PORT + "/v2/languages");
    private static final URI OLLAMA_CHAT = URI.create("http://127.0.0.1:11434/api/chat");
    private static final String DEFAULT_API_BASE = "https://api.openai.com/v1";
    private static final Set<String> CHECK_FIELDS = Set.of("text", "language", "level", "motherTongue",
            "preferredVariants", "enabledRules", "disabledRules", "enabledCategories",
            "disabledCategories", "enabledOnly");
    private static final String MODEL_NAME = "[A-Za-z0-9._:/-]{1,100}";
    // Keychain item written by Configurar-IA-API.command; the account is the endpoint host,
    // so a key saved for one provider is never sent to another.
    private static final String KEY_SERVICE = "artt-corretor-api-key";
    private static final int LOCAL_AI_SECONDS = 45;
    private static final int REMOTE_AI_SECONDS = 25;
    private static final int REMOTE_CALLS_PER_WINDOW = 60;
    private static final long REMOTE_WINDOW_MILLIS = 10 * 60_000L;
    private static final int REMOTE_CALLS_PER_DAY = 500;
    // Punctuation a correction may add, remove or swap. Every other symbol is kept as written.
    private static final String FREE_PUNCTUATION = ".,;:!?…\"'“”‘’«»()-–—¿¡";
    // Addresses, paths, markup and similar literals: a spelling "fix" inside them breaks them.
    private static final Pattern LITERAL = Pattern.compile(
            "\\S*(?:@|://|[/\\\\_#~=&<>|^*`\\[\\]{}]|[\\p{L}\\p{N}]\\.[\\p{L}\\p{N}])\\S*");
    private static final Pattern WORD = Pattern.compile("[\\p{L}\\p{N}]+(?:['’][\\p{L}]+)?");
    private static final Pattern PROTECTED = Pattern.compile("(?iu)\\b(?:não|nao|nunca|jamais|nem|sem|será|sera|seria|talvez)\\b");
    private static final Pattern GREETING_QUESTION = Pattern.compile(
            "(?ium)^[ \\t]*(olá|oi)[ \\t]+(tudo[ \\t]+bem)(\\??)[ \\t]*$");
    private static final Pattern GREETING_EXTENDED_QUESTION = Pattern.compile(
            "(?ium)^[ \\t]*(olá|oi)[ \\t]+(tudo[ \\t]+bem[ \\t]+por[ \\t]+aí\\?)[ \\t]*$");
    private static final Pattern GREETING_VOCATIVE = Pattern.compile(
            "(?ium)^[ \\t]*(olá|oi)[ \\t]+([\\p{L}]{2,30})([.!?])[ \\t]*$");
    private static final Set<String> SAFE_ACCENTS = Set.of("amanha>amanhã", "voce>você",
            "ja>já", "tambem>também", "tem>têm", "têm>tem", "vem>vêm", "vêm>vem");
    // Singular/plural pairs (suffix, suffix, shortest stem) on accent-free forms. Number
    // agreement is the one correction LanguageTool often leaves to the model.
    private static final Object[][] NUMBER_SUFFIXES = {
            {"", "s", 3}, {"", "es", 3}, {"m", "ns", 1}, {"l", "is", 3}, {"il", "eis", 2},
            {"ao", "oes", 1}, {"ao", "aes", 1}, {"ao", "aos", 1},
            {"a", "am", 3}, {"e", "em", 3}, {"ou", "aram", 2}, {"eu", "eram", 2}, {"iu", "iram", 2},
            {"ra", "rao", 2}, {"r", "rem", 3}, {"z", "zem", 2}};
    private static final Set<String> NUMBER_PAIRS = Set.of("o>os", "a>as", "à>às", "do>dos", "da>das",
            "no>nos", "na>nas", "ao>aos", "é>são", "está>estão", "vai>vão", "dá>dão", "ia>iam",
            "foi>foram", "deu>deram", "viu>viram", "leu>leram", "fez>fizeram", "teve>tiveram",
            "disse>disseram", "quis>quiseram", "veio>vieram", "esteve>estiveram", "trouxe>trouxeram",
            "soube>souberam", "pôs>puseram", "pôde>puderam", "vê>veem", "lê>leem");
    private static final ProxySelector DIRECT = new ProxySelector() {
        public List<Proxy> select(URI uri) { return List.of(Proxy.NO_PROXY); }
        public void connectFailed(URI uri, SocketAddress address, IOException error) { }
    };
    private static final HttpClient CLIENT = HttpClient.newBuilder()
            .connectTimeout(Duration.ofSeconds(2))
            .followRedirects(HttpClient.Redirect.NEVER)
            .proxy(DIRECT)
            .build();
    // Only used when the user configured an API provider. Redirects stay off so the key
    // and the text can only reach the configured host.
    private static final HttpClient REMOTE_CLIENT = HttpClient.newBuilder()
            .version(HttpClient.Version.HTTP_1_1)
            .connectTimeout(Duration.ofSeconds(6))
            .followRedirects(HttpClient.Redirect.NEVER)
            .proxy(DIRECT)
            .build();
    private static final ScheduledExecutorService DEADLINES = Executors.newSingleThreadScheduledExecutor(task -> {
        Thread thread = new Thread(task, "artt-http-deadlines");
        thread.setDaemon(true);
        return thread;
    });

    private record Result(int status, byte[] body) {}
    private record CacheEntry(Result result, long expiresAt, int bytes) {}
    /** Where "Melhorar com IA" runs: a local Ollama model, or an API the user configured. */
    private record AiSettings(boolean remote, String model, URI endpoint) {
        /** Host shown to the user and used as the keychain account, e.g. api.openai.com. */
        String host() {
            if (endpoint == null) return null;
            String host = endpoint.getHost().toLowerCase(Locale.ROOT);
            return endpoint.getPort() < 0 ? host : host + ":" + endpoint.getPort();
        }
    }
    /** A rewrite that ends with a specific error code for the clients. Carries no text. */
    private static final class AiFailure extends Exception {
        private static final long serialVersionUID = 1L;
        final int status;
        final String code;
        AiFailure(int status, String code) { super(code, null, false, false); this.status = status; this.code = code; }
    }
    private final Path root;
    private final Process languageTool;
    private final Map<String, CacheEntry> cache = new LinkedHashMap<>(128, .75f, true);
    private final ConcurrentHashMap<String, CompletableFuture<Result>> pending = new ConcurrentHashMap<>();
    // One model call at a time, and the newest request wins: a client that gave up cannot
    // report it, so its call is cancelled when the next one arrives.
    private final Object rewriteLock = new Object();
    private CompletableFuture<HttpResponse<InputStream>> modelCall;
    private long rewriteTurn;
    private volatile boolean ready;
    private final AtomicLong hits = new AtomicLong();
    private final AtomicLong misses = new AtomicLong();
    private final AtomicLong shared = new AtomicLong();
    private final java.util.ArrayDeque<Long> remoteCalls = new java.util.ArrayDeque<>();
    private long remoteDay;
    private int remoteDayCalls;
    private int cacheBytes;
    private String keyCheckedFor;
    private boolean keyCheckedPresent;
    private long keyCheckedAt;

    private ArttEngine(Path root, Process languageTool) {
        this.root = root;
        this.languageTool = languageTool;
    }

    public static void main(String[] args) throws Exception {
        if (args.length != 3) throw new IllegalArgumentException("Expected engine root, LanguageTool root, and Java binary");
        Path root = Path.of(args[0]);
        Path ltRoot = Path.of(args[1]);
        String javaBinary = args[2];
        // LanguageTool logs one line per check (sizes and timings, never text). Start over
        // when the files grow instead of letting them fill the disk.
        for (String log : List.of("lt-stdout.log", "lt-stderr.log")) {
            try { if (Files.size(root.resolve(log)) > 5 * 1024 * 1024) Files.delete(root.resolve(log)); }
            catch (IOException absent) { }
        }
        // A client that stalls while sending or receiving must not hold a worker forever.
        if (System.getProperty("sun.net.httpserver.maxReqTime") == null)
            System.setProperty("sun.net.httpserver.maxReqTime", "15");
        if (System.getProperty("sun.net.httpserver.maxRspTime") == null)
            System.setProperty("sun.net.httpserver.maxRspTime", "120");
        Process child = new ProcessBuilder(javaBinary, "-Xms128m", "-Xmx768m",
                "-Djava.awt.headless=true", "-Djava.net.preferIPv4Stack=true",
                "-cp", ltRoot.resolve("languagetool-server.jar").toString(),
                "org.languagetool.server.HTTPServer", "--config", root.resolve("server.properties").toString(),
                "--port", String.valueOf(LT_PORT))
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
        // The port answers before LanguageTool is up, so clients can say "starting" instead
        // of "not installed" during the first seconds after login.
        HttpServer server = HttpServer.create(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), PORT), 0);
        server.createContext("/", engine::handle);
        server.setExecutor(Executors.newFixedThreadPool(8));
        server.start();
        try {
            engine.waitForLanguageTool();
            // LanguageTool builds its Portuguese rules on the first check (about two seconds).
            // Do it now, with the options the clients use, so nobody waits for it.
            languageToolCheck("Olá, este é um teste de aquecimento.", "pt-BR");
        } catch (Exception failed) {
            System.err.println("artt engine could not start LanguageTool");
            System.exit(1);
        }
        engine.ready = true;
        System.out.println("artt engine ready on " + SELF_HOST);
    }

    private static int port(String property, int fallback) {
        Integer value = Integer.getInteger(property);
        return value != null && value >= 1024 && value <= 65535 ? value : fallback;
    }

    private static int freePort() {
        try (java.net.ServerSocket socket = new java.net.ServerSocket(0, 1,
                InetAddress.getByAddress(new byte[] {127, 0, 0, 1}))) {
            return socket.getLocalPort();
        } catch (IOException unavailable) { throw new ExceptionInInitializerError(unavailable); }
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
        throw new IOException("LanguageTool did not become ready on 127.0.0.1:" + LT_PORT);
    }

    private void handle(HttpExchange exchange) throws IOException {
        try {
            String host = exchange.getRequestHeaders().getFirst("Host");
            String origin = exchange.getRequestHeaders().getFirst("Origin");
            if (!SELF_HOST.equals(host) ||
                    (origin != null && !origin.matches("chrome-extension://[a-p]{32}"))) {
                send(exchange, error(403, "FORBIDDEN"), null); return;
            }
            String path = exchange.getRequestURI().getPath();
            String method = exchange.getRequestMethod();
            if (!ready) {
                JsonObject starting = new JsonObject();
                if ("/v1/health".equals(path)) starting.addProperty("status", "starting");
                else starting.addProperty("error", "ENGINE_STARTING");
                send(exchange, json(starting, 503), null); return;
            }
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
                AiSettings ai = aiSettings();
                boolean keyMissing = ai != null && ai.remote() && !apiKeyPresent(ai.host());
                health.addProperty("aiConfigured", ai != null && !keyMissing);
                if (ai != null) {
                    health.addProperty("aiModel", ai.model());
                    health.addProperty("aiProvider", ai.remote() ? "api" : "local");
                    // Clients must show this host and ask before any text leaves the computer.
                    health.addProperty("aiRemote", ai.remote());
                    if (ai.remote()) health.addProperty("aiHost", ai.host());
                    if (keyMissing) health.addProperty("aiKeyMissing", true);
                }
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
        // Only checking options go to LanguageTool; "callback", "data" or credentials do not.
        if (!onlyCheckFields(body)) { send(exchange, error(400, "INVALID_REQUEST"), null); return; }
        String key = Base64.getEncoder().encodeToString(body);
        Result cached = cached(key);
        if (cached != null) { hits.incrementAndGet(); send(exchange, cached, "HIT"); return; }
        CompletableFuture<Result> future = new CompletableFuture<>();
        CompletableFuture<Result> existing = pending.putIfAbsent(key, future);
        if (existing != null) {
            shared.incrementAndGet();
            try { send(exchange, existing.get(40, TimeUnit.SECONDS), "COALESCED"); }
            catch (InterruptedException e) { Thread.currentThread().interrupt(); send(exchange, error(503, "ENGINE_UNAVAILABLE"), null); }
            catch (ExecutionException | java.util.concurrent.TimeoutException e) { send(exchange, error(503, "ENGINE_UNAVAILABLE"), null); }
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

    private static boolean onlyCheckFields(byte[] body) {
        try {
            for (String field : new String(body, StandardCharsets.UTF_8).split("&", -1)) {
                int equals = field.indexOf('=');
                if (equals < 0 || !CHECK_FIELDS.contains(
                        URLDecoder.decode(field.substring(0, equals), StandardCharsets.UTF_8))) return false;
            }
            return true;
        } catch (Exception invalid) { return false; }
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
        AiSettings ai = aiSettings();
        if (ai == null) { send(exchange, error(503, "AI_UNAVAILABLE"), null); return; }
        if (ai.remote()) {
            // Text only leaves this computer when the client states that the user saw this
            // exact destination and agreed to it for this request.
            JsonElement consent = input.get("remote");
            boolean agreed = consent != null && consent.isJsonPrimitive()
                    && consent.getAsJsonPrimitive().isBoolean() && consent.getAsBoolean();
            if (!agreed || !ai.host().equalsIgnoreCase(stringField(input, "remoteHost"))) {
                JsonObject needed = new JsonObject();
                needed.addProperty("error", "REMOTE_CONSENT_REQUIRED");
                needed.addProperty("aiHost", ai.host());
                send(exchange, json(needed, 428), null); return;
            }
        } else if (!localModelAvailable(ai.model())) {
            send(exchange, error(503, "AI_UNAVAILABLE"), null); return;
        }
        long turn;
        synchronized (rewriteLock) {
            turn = ++rewriteTurn;
            if (modelCall != null) modelCall.cancel(true);
        }
        try {
            JsonObject originalCheck = languageToolCheck(text, language);
            if (originalCheck == null) { send(exchange, error(503, "ENGINE_UNAVAILABLE"), null); return; }
            Set<String> licensedEdits = licensedEdits(text, originalCheck);
            String proposal = ai.remote() ? apiRewrite(ai, text, language, turn)
                    : localRewrite(ai.model(), text, language, turn);
            // Models answer without the outer whitespace; the field keeps its own.
            int first = 0, last = text.length();
            while (first < last && Character.isWhitespace(text.charAt(first))) first++;
            while (last > first && Character.isWhitespace(text.charAt(last - 1))) last--;
            String candidate = text.substring(0, first) + proposal.strip() + text.substring(last);
            JsonObject answer = new JsonObject();
            answer.addProperty("remote", ai.remote());
            if (candidate.equals(text)) {
                answer.addProperty("text", text);
                answer.addProperty("unchanged", true);
                send(exchange, json(answer, 200), null); return;
            }
            String repaired = repairRewrite(text, candidate, licensedEdits);
            if (repaired.equals(text) || !safeRewrite(text, repaired, licensedEdits)) {
                send(exchange, error(422, "UNSAFE_REWRITE"), null); return;
            }
            JsonObject proposedCheck = languageToolCheck(repaired, language);
            if (proposedCheck == null) { send(exchange, error(503, "ENGINE_UNAVAILABLE"), null); return; }
            if (!noNewLanguageToolErrors(text, repaired, originalCheck, proposedCheck)) {
                send(exchange, error(422, "UNSAFE_REWRITE"), null); return;
            }
            answer.addProperty("text", repaired);
            send(exchange, json(answer, 200), null);
        } catch (AiFailure failure) {
            send(exchange, error(failure.status, failure.code), null);
        } catch (Exception exception) {
            boolean superseded;
            synchronized (rewriteLock) { superseded = turn != rewriteTurn; }
            if (superseded) send(exchange, error(409, "SUPERSEDED"), null);
            else if (exception instanceof java.net.http.HttpTimeoutException) send(exchange, error(504, "TIMEOUT"), null);
            else send(exchange, error(503, "AI_UNAVAILABLE"), null);
        }
    }

    /** Sends the model request for this turn and waits, unless a newer request took over. */
    private HttpResponse<InputStream> callModel(HttpClient client, HttpRequest request, long turn) throws Exception {
        CompletableFuture<HttpResponse<InputStream>> call;
        synchronized (rewriteLock) {
            if (turn != rewriteTurn) throw new AiFailure(409, "SUPERSEDED");
            call = client.sendAsync(request, HttpResponse.BodyHandlers.ofInputStream());
            modelCall = call;
        }
        try {
            return call.get();
        } catch (java.util.concurrent.CancellationException | ExecutionException failed) {
            // A cancelled call can surface as a cancellation or as a closed connection.
            synchronized (rewriteLock) { if (turn != rewriteTurn) throw new AiFailure(409, "SUPERSEDED"); }
            if (failed.getCause() instanceof Exception cause) throw cause;
            throw failed;
        } finally {
            synchronized (rewriteLock) { if (modelCall == call) modelCall = null; }
        }
    }

    /** Reads ai.properties on every use, so the configuration scripts take effect without a restart. */
    private AiSettings aiSettings() {
        Properties settings = new Properties();
        try (InputStream file = Files.newInputStream(root.resolve("ai.properties"))) { settings.load(file); }
        catch (IOException | IllegalArgumentException unreadable) { return null; }
        if (!"true".equals(settings.getProperty("enabled", "").trim())) return null;
        String provider = settings.getProperty("provider", "local").trim();
        if ("local".equals(provider)) {
            String model = settings.getProperty("model", "").trim();
            // Ollama can proxy "cloud" models; the local provider must never leave this computer.
            return model.matches(MODEL_NAME) && !model.toLowerCase(Locale.ROOT).contains("cloud")
                    ? new AiSettings(false, model, null) : null;
        }
        if (!"api".equals(provider)) return null;
        String model = settings.getProperty("api.model", "").trim();
        URI endpoint = apiEndpoint(settings.getProperty("api.base_url", "").trim());
        return model.matches(MODEL_NAME) && endpoint != null ? new AiSettings(true, model, endpoint) : null;
    }

    /**
     * Chat endpoint for the base URL of an OpenAI-compatible API (https://api.openai.com/v1).
     * It comes only from ai.properties, never from a request.
     */
    private static URI apiEndpoint(String value) {
        try {
            String base = value.isEmpty() ? DEFAULT_API_BASE : value;
            while (base.endsWith("/")) base = base.substring(0, base.length() - 1);
            URI uri = new URI(base + "/chat/completions");
            String scheme = uri.getScheme(), host = uri.getHost();
            if (scheme == null || host == null || uri.getRawUserInfo() != null
                    || uri.getRawQuery() != null || uri.getRawFragment() != null) return null;
            // HTTPS needs a real host name: no IP literals, no single-label names.
            if ("https".equals(scheme))
                return host.matches("(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\\.)+[a-z][a-z0-9-]*[a-z0-9]") ? uri : null;
            // Plain HTTP only reaches a server on this same computer, and never this engine.
            boolean loopback = host.equals("127.0.0.1") || host.equals("[::1]");
            int port = uri.getPort();
            return "http".equals(scheme) && loopback && port > 0 && port != PORT && port != LT_PORT ? uri : null;
        } catch (Exception invalid) { return null; }
    }

    private static String systemPrompt(String language, boolean json) {
        return "Revise ortografia, concordância, regência, crase e pontuação em "
                + ("pt-PT".equals(language) ? "português de Portugal" : "português do Brasil")
                + ". Faça apenas as correções necessárias. Preserve sentido, perguntas, negações, "
                + "nomes, números, símbolos e quebras de linha. Não mude a posição de vírgulas junto a 'não'. Exemplo: "
                + "\"agora quando eu escrevo auqi sera que ele corrige\" -> "
                + "\"Agora, quando eu escrevo aqui, será que ele corrige?\". "
                + (json ? "Retorne apenas JSON {\"text\":\"...\"}."
                : "Responda somente com o texto corrigido, sem comentários, sem aspas e sem marcação.");
    }

    private static JsonObject chatMessage(String role, String content) {
        JsonObject message = new JsonObject();
        message.addProperty("role", role);
        message.addProperty("content", content);
        return message;
    }

    /** Asks the local Ollama model. Nothing leaves 127.0.0.1. */
    private String localRewrite(String model, String text, String language, long turn) throws Exception {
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
        JsonArray required = new JsonArray(); required.add("text");
        schema.add("required", required);
        payload.add("format", schema);
        JsonArray messages = new JsonArray();
        messages.add(chatMessage("system", systemPrompt(language, true)));
        messages.add(chatMessage("user", text));
        payload.add("messages", messages);
        // The first call after a pause also loads the model into memory, which takes most of this time.
        HttpRequest request = HttpRequest.newBuilder(OLLAMA_CHAT).timeout(Duration.ofSeconds(LOCAL_AI_SECONDS))
                .header("Content-Type", "application/json").POST(HttpRequest.BodyPublishers.ofString(payload.toString())).build();
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(LOCAL_AI_SECONDS);
        HttpResponse<InputStream> response = callModel(CLIENT, request, turn);
        byte[] responseBody = readBounded(response.body(), MAX_RESPONSE_BYTES, deadline);
        if (response.statusCode() != 200 || responseBody == null) throw new AiFailure(503, "AI_UNAVAILABLE");
        JsonObject output = JsonParser.parseString(new String(responseBody, StandardCharsets.UTF_8)).getAsJsonObject();
        if (!output.has("done") || !output.get("done").getAsBoolean()
                || !"stop".equals(stringField(output, "done_reason"))) throw new AiFailure(503, "AI_UNAVAILABLE");
        String modelResponse = stringField(output.getAsJsonObject("message"), "content");
        if (modelResponse == null) throw new AiFailure(503, "AI_UNAVAILABLE");
        String rewritten = stringField(JsonParser.parseString(modelResponse).getAsJsonObject(), "text");
        if (rewritten == null || rewritten.isBlank()) throw new AiFailure(503, "AI_UNAVAILABLE");
        return rewritten;
    }

    /**
     * Asks the OpenAI-compatible API the user configured. This is the only code path that
     * sends text outside this computer, and only to the host the user agreed to.
     */
    private String apiRewrite(AiSettings ai, String text, String language, long turn) throws Exception {
        String key = apiKey(ai.host());
        if (key == null) throw new AiFailure(503, "AI_KEY_MISSING");
        if (!remoteBudget()) throw new AiFailure(429, "AI_LIMIT");
        JsonObject payload = new JsonObject();
        payload.addProperty("model", ai.model());
        payload.addProperty("stream", false);
        JsonArray messages = new JsonArray();
        messages.add(chatMessage("system", systemPrompt(language, false)));
        messages.add(chatMessage("user", text));
        payload.add("messages", messages);
        HttpRequest request = HttpRequest.newBuilder(ai.endpoint()).timeout(Duration.ofSeconds(REMOTE_AI_SECONDS))
                .header("Content-Type", "application/json").header("Authorization", "Bearer " + key)
                .POST(HttpRequest.BodyPublishers.ofString(payload.toString())).build();
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(REMOTE_AI_SECONDS);
        HttpResponse<InputStream> response;
        byte[] responseBody;
        try {
            response = callModel(REMOTE_CLIENT, request, turn);
            responseBody = readBounded(response.body(), MAX_RESPONSE_BYTES, deadline);
        } catch (java.net.http.HttpConnectTimeoutException unreachable) {
            throw new AiFailure(503, "AI_NETWORK");
        } catch (java.net.http.HttpTimeoutException timeout) {
            throw timeout;
        } catch (IOException | java.nio.channels.UnresolvedAddressException network) {
            throw new AiFailure(503, "AI_NETWORK");
        }
        int status = response.statusCode();
        if (status == 401 || status == 403) throw new AiFailure(503, "AI_KEY_REJECTED");
        if (status == 429) throw new AiFailure(429, "AI_PROVIDER_LIMIT");
        if (status == 400 || status == 404 || status == 422) throw new AiFailure(503, "AI_REQUEST_REJECTED");
        if (status != 200 || responseBody == null) throw new AiFailure(503, "AI_UNAVAILABLE");
        // The provider's answer is parsed here and never logged or forwarded as it came.
        JsonObject output = JsonParser.parseString(new String(responseBody, StandardCharsets.UTF_8)).getAsJsonObject();
        JsonObject choice = output.getAsJsonArray("choices").get(0).getAsJsonObject();
        String finish = stringField(choice, "finish_reason");
        String content = stringField(choice.getAsJsonObject("message"), "content");
        if (finish != null && !"stop".equals(finish) || content == null || content.isBlank())
            throw new AiFailure(503, "AI_UNAVAILABLE");
        return unwrapModelText(text, content);
    }

    /** Some models wrap the answer in a code fence or mirror a JSON envelope. */
    private static String unwrapModelText(String source, String content) {
        String value = content.strip(), original = source.strip();
        if (!original.startsWith("```") && value.startsWith("```") && value.endsWith("```") && value.length() > 6) {
            int firstLine = value.indexOf('\n');
            if (firstLine > 0 && firstLine < value.length() - 3)
                value = value.substring(firstLine + 1, value.length() - 3).strip();
        }
        if (!original.startsWith("{") && value.startsWith("{") && value.endsWith("}")) {
            try {
                String inner = stringField(JsonParser.parseString(value).getAsJsonObject(), "text");
                if (inner != null) value = inner;
            } catch (Exception ignored) { }
        }
        return value;
    }

    /** Stops a runaway client from spending the user's API credits. */
    private boolean remoteBudget() {
        synchronized (remoteCalls) {
            long now = System.currentTimeMillis();
            while (!remoteCalls.isEmpty() && now - remoteCalls.peekFirst() > REMOTE_WINDOW_MILLIS) remoteCalls.pollFirst();
            long today = now / 86_400_000L;
            if (today != remoteDay) { remoteDay = today; remoteDayCalls = 0; }
            if (remoteCalls.size() >= REMOTE_CALLS_PER_WINDOW || remoteDayCalls >= REMOTE_CALLS_PER_DAY) return false;
            remoteCalls.addLast(now);
            remoteDayCalls++;
            return true;
        }
    }

    /** Reads the API key from the user's login keychain. It is never logged, cached or returned. */
    private static String apiKey(String account) {
        byte[] output = keychain(account, true);
        if (output == null) return null;
        String key = new String(output, StandardCharsets.US_ASCII).strip();
        // Printable ASCII only: nothing that could start another HTTP header.
        return key.matches("[\\x21-\\x7E]{8,512}") ? key : null;
    }

    /** Whether a key is saved for this host, without reading the key itself. */
    private boolean apiKeyPresent(String account) {
        synchronized (remoteCalls) {
            long now = System.currentTimeMillis();
            if (!account.equals(keyCheckedFor) || now - keyCheckedAt > 15_000) {
                keyCheckedPresent = keychain(account, false) != null;
                keyCheckedFor = account;
                keyCheckedAt = now;
            }
            return keyCheckedPresent;
        }
    }

    private static byte[] keychain(String account, boolean reveal) {
        if (account == null || !account.matches("[a-z0-9.:\\[\\]-]{1,255}")) return null;
        List<String> command = new ArrayList<>(List.of("/usr/bin/security", "find-generic-password",
                "-s", KEY_SERVICE, "-a", account));
        if (reveal) command.add("-w");
        Process process = null;
        try {
            ProcessBuilder builder = new ProcessBuilder(command)
                    .redirectInput(ProcessBuilder.Redirect.from(new java.io.File("/dev/null")))
                    .redirectError(ProcessBuilder.Redirect.DISCARD);
            builder.environment().keySet().retainAll(Set.of("HOME", "USER", "LOGNAME"));
            if (!reveal) builder.redirectOutput(ProcessBuilder.Redirect.DISCARD);
            process = builder.start();
            Process running = process;
            // A locked keychain could wait for the user forever; give up instead.
            ScheduledFuture<?> cutoff = DEADLINES.schedule(() -> { running.destroyForcibly(); }, 3, TimeUnit.SECONDS);
            try {
                byte[] output = reveal ? process.getInputStream().readNBytes(1024) : new byte[0];
                return process.waitFor(3, TimeUnit.SECONDS) && process.exitValue() == 0 ? output : null;
            } finally { cutoff.cancel(false); }
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
            return null;
        } catch (IOException unavailable) {
            return null;
        } finally { if (process != null) process.destroyForcibly(); }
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
        if (!guardedSymbols(source).equals(guardedSymbols(candidate))) return false;
        if (!literals(source).equals(literals(candidate))) return false;
        List<String> before = words(source);
        List<String> after = words(candidate);
        if (before.isEmpty() || after.isEmpty() || after.size() > before.size() + 1) return false;
        if (!anchors(source, '\n').equals(anchors(candidate, '\n'))) return false;
        List<Integer> sourceQuestions = anchors(source, '?');
        List<Integer> candidateQuestions = anchors(candidate, '?');
        if (!sourceQuestions.isEmpty() && !sourceQuestions.equals(candidateQuestions)) return false;
        if (Pattern.compile("(?iu)\\bser[aá]\\s+que\\b").matcher(source).find()
                && !implicitQuestionsPreserved(candidate)) return false;
        if (!negationCommas(source).equals(negationCommas(candidate))) return false;
        if (!protectedWords(source).equals(protectedWords(candidate))) return false;
        String numbers = "(?<![\\p{L}\\p{N}])[+\\-−]?(?:R\\$\\s*)?\\d+(?:[.,]\\d+)*(?:%)?";
        if (!exactWords(source, numbers).equals(exactWords(candidate, numbers))) return false;
        for (String name : before) {
            if (!nameLike(name)) continue;
            if (name.substring(1).codePoints().anyMatch(Character::isUpperCase)) {
                if (!after.contains(name)) return false;
            } else if (after.stream().noneMatch(word -> normalized(word).equals(normalized(name)))) {
                return false;
            }
        }
        int changed = 0;
        int i = 0, j = 0;
        for (; i < before.size() && j < after.size();) {
            String left = normalized(before.get(i));
            String right = normalized(after.get(j));
            if (acceptableEdit(before.get(i), after.get(j), licensedEdits)) {
                if (!left.equals(right)) changed++;
                i++; j++; continue;
            }
            // A missing space may be restored: "escrevoaqui" -> "escrevo aqui".
            if (!left.equals(right) && j + 1 < after.size()
                    && near(left, right + normalized(after.get(j + 1)), 2)
                    && licensedEdits.contains(left + ">" + right + normalized(after.get(j + 1)))) {
                changed++; i++; j += 2; continue;
            }
            return false;
        }
        return i == before.size() && j == after.size() && changed <= Math.max(2, (before.size() + 3) / 4);
    }

    /** Whether one word of the source may become this word of the candidate. */
    private static boolean acceptableEdit(String from, String to, Set<String> licensedEdits) {
        String left = normalized(from), right = normalized(to);
        if (left.equals(right)) {
            // Same letters: only case, or an accent that LanguageTool asked for.
            String exactFrom = from.toLowerCase(Locale.ROOT), exactTo = to.toLowerCase(Locale.ROOT);
            return exactFrom.equals(exactTo) || licensedEdits.contains(left + ">" + right)
                    || SAFE_ACCENTS.contains(exactFrom + ">" + exactTo);
        }
        if (nameLike(from) || hasDigit(from) || hasDigit(to)
                || PROTECTED.matcher(from).matches() || PROTECTED.matcher(to).matches()) return false;
        return near(left, right, 2) && licensedEdits.contains(left + ">" + right) || numberVariant(from, to);
    }

    /** True when the two words differ only in grammatical number, as in "chegou" and "chegaram". */
    private static boolean numberVariant(String from, String to) {
        String exactFrom = from.toLowerCase(Locale.ROOT), exactTo = to.toLowerCase(Locale.ROOT);
        if (NUMBER_PAIRS.contains(exactFrom + ">" + exactTo) || NUMBER_PAIRS.contains(exactTo + ">" + exactFrom)) return true;
        String left = normalized(from), right = normalized(to);
        for (Object[] rule : NUMBER_SUFFIXES) {
            String singular = (String) rule[0], plural = (String) rule[1];
            int stem = (Integer) rule[2];
            if (numberForm(left, right, singular, plural, stem) || numberForm(right, left, singular, plural, stem)) return true;
        }
        return false;
    }

    private static boolean numberForm(String one, String many, String singular, String plural, int shortestStem) {
        if (!one.endsWith(singular) || !many.endsWith(plural)) return false;
        String stem = one.substring(0, one.length() - singular.length());
        return stem.length() >= shortestStem && stem.equals(many.substring(0, many.length() - plural.length()));
    }

    /**
     * Keeps the model's acceptable corrections and puts the source back wherever the guard
     * would refuse a word or a separator, so one bad edit does not discard the whole answer.
     * Only possible while both texts have the same number of words.
     */
    private static String repairRewrite(String source, String candidate, Set<String> licensedEdits) {
        List<int[]> before = spans(WORD, source), after = spans(WORD, candidate);
        if (before.isEmpty() || before.size() != after.size()) return candidate;
        List<int[]> literalSpans = literalSpans(source);
        StringBuilder repaired = new StringBuilder(candidate.length() + 16);
        int sourceCursor = 0, candidateCursor = 0, previousLiteral = -1;
        String previous = null;
        for (int k = 0; k <= before.size(); k++) {
            boolean end = k == before.size();
            int sourceStart = end ? source.length() : before.get(k)[0];
            int candidateStart = end ? candidate.length() : after.get(k)[0];
            String sourceGap = source.substring(sourceCursor, sourceStart);
            String candidateGap = candidate.substring(candidateCursor, candidateStart);
            String from = end ? null : source.substring(sourceStart, before.get(k)[1]);
            int literal = -1;
            for (int index = 0; !end && index < literalSpans.size(); index++)
                if (literalSpans.get(index)[0] <= sourceStart && before.get(k)[1] <= literalSpans.get(index)[1]) literal = index;
            boolean insideLiteral = literal >= 0 && literal == previousLiteral;
            repaired.append(insideLiteral || keepSourceGap(sourceGap, candidateGap, previous, from) ? sourceGap : candidateGap);
            if (end) break;
            String to = candidate.substring(candidateStart, after.get(k)[1]);
            if (literal >= 0) repaired.append(from);
            else if (acceptableEdit(from, to, licensedEdits)) repaired.append(to);
            else {
                // The source word comes back, capitalized if the model started a sentence with it.
                boolean sentenceStart = k == 0 || candidateGap.matches("(?s).*[.!?…\\n].*");
                int head = from.codePointAt(0);
                if (sentenceStart && Character.isUpperCase(to.codePointAt(0)) && from.equals(from.toLowerCase(Locale.ROOT)))
                    repaired.appendCodePoint(Character.toUpperCase(head)).append(from, Character.charCount(head), from.length());
                else repaired.append(from);
            }
            sourceCursor = before.get(k)[1];
            candidateCursor = after.get(k)[1];
            previous = from;
            previousLiteral = literal;
        }
        return repaired.toString();
    }

    /** A separator keeps the source form when the model touched something the guard protects. */
    private static boolean keepSourceGap(String sourceGap, String candidateGap, String previousWord, String nextWord) {
        if (sourceGap.equals(candidateGap)) return false;
        if (sourceGap.chars().filter(c -> c == '\n').count() != candidateGap.chars().filter(c -> c == '\n').count()) return true;
        if (!guardedSymbols(sourceGap).equals(guardedSymbols(candidateGap))) return true;
        if (sourceGap.indexOf('?') >= 0 && candidateGap.indexOf('?') < 0) return true;
        if (hasDigit(previousWord) || hasDigit(nextWord)) return true;
        return previousWord != null && normalized(previousWord).equals("nao")
                && sourceGap.stripLeading().startsWith(",") != candidateGap.stripLeading().startsWith(",");
    }

    private static boolean hasDigit(String word) {
        return word != null && word.codePoints().anyMatch(Character::isDigit);
    }

    /** Symbols a correction never needs to touch: operators, currency, markup, emoji. */
    private static List<Integer> guardedSymbols(String text) {
        return text.codePoints().filter(cp -> {
            if (Character.isLetterOrDigit(cp) || Character.isWhitespace(cp) || Character.isSpaceChar(cp)
                    || FREE_PUNCTUATION.indexOf(cp) >= 0) return false;
            int type = Character.getType(cp);
            return type != Character.NON_SPACING_MARK && type != Character.ENCLOSING_MARK
                    && type != Character.COMBINING_SPACING_MARK;
        }).boxed().toList();
    }

    private static List<int[]> spans(Pattern pattern, String text) {
        List<int[]> result = new ArrayList<>();
        Matcher matcher = pattern.matcher(text);
        while (matcher.find()) result.add(new int[] {matcher.start(), matcher.end()});
        return result;
    }

    /** Spans of addresses, paths and markup, without the sentence punctuation around them. */
    private static List<int[]> literalSpans(String text) {
        List<int[]> result = new ArrayList<>();
        for (int[] span : spans(LITERAL, text)) {
            int start = span[0], end = span[1];
            while (start < end && FREE_PUNCTUATION.indexOf(text.charAt(start)) >= 0) start++;
            while (end > start && FREE_PUNCTUATION.indexOf(text.charAt(end - 1)) >= 0) end--;
            if (start < end) result.add(new int[] {start, end});
        }
        return result;
    }

    private static List<String> literals(String text) {
        List<String> result = new ArrayList<>();
        for (int[] span : literalSpans(text)) result.add(text.substring(span[0], span[1]));
        return result;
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

    /** Keep explicit questions and line breaks attached to the same words. */
    private static List<Integer> anchors(String text, char symbol) {
        List<Integer> anchors = new ArrayList<>();
        int wordsBefore = 0;
        Matcher matcher = WORD.matcher(text);
        int nextWord = matcher.find() ? matcher.start() : text.length();
        for (int position = 0; position < text.length(); position++) {
            while (nextWord <= position) {
                wordsBefore++;
                nextWord = matcher.find() ? matcher.start() : text.length() + 1;
            }
            if (text.charAt(position) == symbol) anchors.add(wordsBefore);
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

    /** Capitalized, mixed-case or all-caps words may be names LanguageTool does not know. */
    private static boolean nameLike(String word) {
        return word.length() > 2 && Character.isUpperCase(word.codePointAt(0))
                || word.length() > 1 && (word.substring(1).codePoints().anyMatch(Character::isUpperCase)
                || word.equals(word.toUpperCase(Locale.ROOT)) && word.codePoints().anyMatch(Character::isLetter));
    }

    /** The proposal may keep errors the source already had, but it may not bring new ones. */
    private static boolean noNewLanguageToolErrors(String source, String candidate,
                                                   JsonObject originalCheck, JsonObject proposedCheck) {
        Map<String, Integer> old = matchFingerprints(source, originalCheck);
        for (Map.Entry<String, Integer> entry : matchFingerprints(candidate, proposedCheck).entrySet())
            if (entry.getValue() > old.getOrDefault(entry.getKey(), 0)) return false;
        return true;
    }

    private static JsonObject languageToolCheck(String text, String language) {
        String form = "language=" + URLEncoder.encode(language, StandardCharsets.UTF_8)
                + "&text=" + URLEncoder.encode(text, StandardCharsets.UTF_8);
        Result result = upstream(LT_CHECK, withDefaultPickyProfile(form.getBytes(StandardCharsets.UTF_8)),
                "application/x-www-form-urlencoded", 8);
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
        exchange.getResponseHeaders().set("X-Content-Type-Options", "nosniff");
        if (cacheStatus != null) exchange.getResponseHeaders().set("X-Artt-Cache", cacheStatus);
        exchange.sendResponseHeaders(result.status, result.body.length);
        exchange.getResponseBody().write(result.body);
    }
}
