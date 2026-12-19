package com.beatpeck.server;

import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.io.ByteArrayOutputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.TimeoutException;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.core.env.Environment;
import org.springframework.core.env.Profiles;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ProblemDetail;
import org.springframework.http.ResponseEntity;
import org.springframework.transaction.support.TransactionTemplate;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;

@RestController
class CloudScoreApi {
    private static final String CAPABILITY = "score.parse";
    private static final int MAX_UPLOAD = 8 * 1024 * 1024;
    private static final int MAX_RESULT = 8 * 1024 * 1024;
    private static final int MAX_RENDER_RESULT = 32 * 1024 * 1024;
    private static final Set<String> FORMATS = Set.of("xml", "musicxml", "mxl", "gp", "gpx", "gp3", "gp4", "gp5");
    private static final Set<String> NOTATIONS = Set.of("standard", "tablature", "combined");
    private static final Set<String> RENDER_MODES = Set.of("preview", "playback", "practice", "practice-preview");
    private final Semaphore workers = new Semaphore(2);
    private final Semaphore uploads = new Semaphore(4);
    private final HttpClient http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(3)).build();
    private final Accounts accounts;
    private final TransactionTemplate transactions;
    private final String executable;
    private final String workingDirectory;
    private final URI worker;
    private final boolean localEnabled;
    private final String nodeExecutable;

    CloudScoreApi(Accounts accounts, TransactionTemplate transactions,
                  @Value("${RHYTHM_SCORE_PARSER:}") String executable,
                  @Value("${RHYTHM_SCORE_TOOLS:../tools/score_import}") String workingDirectory,
                  @Value("${RHYTHM_SCORE_WORKER_URL:}") String worker,
                  @Value("${server.address:}") String bindAddress,
                  Environment environment,
                  @Value("${BEATPECK_NODE:}") String nodeExecutable) {
        this.accounts = accounts;
        this.transactions = transactions;
        this.executable = executable;
        this.workingDirectory = workingDirectory;
        this.localEnabled = environment.acceptsProfiles(Profiles.of("local & !production"))
                && "127.0.0.1".equals(bindAddress);
        this.nodeExecutable = nodeExecutable;
        this.worker = worker.isBlank() ? null : URI.create(worker);
        if (this.worker != null && (this.worker.getHost() == null || this.worker.getUserInfo() != null
                || this.worker.getQuery() != null || this.worker.getFragment() != null
                || !Set.of("http", "https").contains(this.worker.getScheme()))) {
            throw new IllegalArgumentException("Invalid score worker URL");
        }
    }

    @PostMapping(path = "/v1/scores/parse/{format}", consumes = MediaType.APPLICATION_OCTET_STREAM_VALUE)
    ResponseEntity<byte[]> parse(@PathVariable String format,
                                 @RequestHeader(name = "Authorization", required = false) String authorization,
                                 HttpServletRequest request) throws IOException {
        String token = AccountApi.bearer(authorization);
        String account = accounts.session(token).accountId();
        Accounts.Capability capability = accounts.capabilities(account).get(CAPABILITY);
        if (!capability.enabled()) throw Accounts.failure(HttpStatus.FORBIDDEN, "FEATURE_FORBIDDEN");
        if (capability.remainingToday() != null && capability.remainingToday() <= 0) {
            throw Accounts.failure(HttpStatus.TOO_MANY_REQUESTS, "QUOTA_EXHAUSTED");
        }
        if (!FORMATS.contains(format)) throw Accounts.failure(HttpStatus.BAD_REQUEST, "UNSUPPORTED_SCORE");
        if (worker == null && (!localEnabled || executable.isBlank())) throw unavailable();
        accounts.limit("score:" + account, 20);
        byte[] score = readScore(request);
        if (!workers.tryAcquire()) throw Accounts.failure(HttpStatus.SERVICE_UNAVAILABLE, "SCORE_PARSER_BUSY");
        try {
            accounts.session(token);
            byte[] result = worker == null ? runLocalParser(format, score) : runWorker("/parse/" + format, score, MAX_RESULT);
            transactions.executeWithoutResult(status -> {
                accounts.session(token);
                accounts.consumeQuota(account, CAPABILITY);
            });
            return ResponseEntity.ok().contentType(MediaType.APPLICATION_JSON).body(result);
        } finally {
            workers.release();
        }
    }

    @PostMapping(path = "/v1/scores/render/{format}/{track}/{notation}/{mode}", consumes = MediaType.APPLICATION_OCTET_STREAM_VALUE)
    ResponseEntity<byte[]> render(@PathVariable String format, @PathVariable int track,
                                   @PathVariable String notation, @PathVariable String mode,
                                   @RequestHeader(name = "Authorization", required = false) String authorization,
                                   HttpServletRequest request) throws IOException {
        String token = AccountApi.bearer(authorization);
        String account = accounts.session(token).accountId();
        if (!accounts.capabilities(account).get(CAPABILITY).enabled()) {
            throw Accounts.failure(HttpStatus.FORBIDDEN, "FEATURE_FORBIDDEN");
        }
        if (!FORMATS.contains(format) || track < 0 || track > 9999
                || !NOTATIONS.contains(notation) || !RENDER_MODES.contains(mode)) {
            throw Accounts.failure(HttpStatus.BAD_REQUEST, "UNSUPPORTED_SCORE");
        }
        if (worker == null) throw unavailable();
        accounts.limit("score-render:" + account, 30);
        byte[] score = readScore(request);
        if (!workers.tryAcquire()) throw Accounts.failure(HttpStatus.SERVICE_UNAVAILABLE, "SCORE_PARSER_BUSY");
        try {
            accounts.session(token);
            String path = "/render/" + format + "/" + track + "/" + notation + "/" + mode;
            byte[] result = runWorker(path, score, MAX_RENDER_RESULT);
            accounts.session(token);
            return ResponseEntity.ok().contentType(MediaType.APPLICATION_JSON).body(result);
        } finally {
            workers.release();
        }
    }

    private byte[] readScore(HttpServletRequest request) throws IOException {
        if (!uploads.tryAcquire()) throw Accounts.failure(HttpStatus.SERVICE_UNAVAILABLE, "SCORE_PARSER_BUSY");
        try {
            byte[] score = BoundedUpload.read(request, MAX_UPLOAD, Duration.ofSeconds(15), "SCORE_TOO_LARGE");
            if (score.length == 0) throw Accounts.failure(HttpStatus.BAD_REQUEST, "INVALID_SCORE");
            return score;
        } finally {
            uploads.release();
        }
    }

    private byte[] runWorker(String path, byte[] score, int maxResult) {
        var request = HttpRequest.newBuilder(worker.resolve(path))
                .header("Content-Type", MediaType.APPLICATION_OCTET_STREAM_VALUE)
                .timeout(Duration.ofSeconds(35)).POST(HttpRequest.BodyPublishers.ofByteArray(score)).build();
        var pending = http.sendAsync(request, info -> {
            var output = new ByteArrayOutputStream();
            return HttpResponse.BodySubscribers.mapping(
                    HttpResponse.BodySubscribers.ofByteArrayConsumer(bytes -> bytes.ifPresent(chunk -> {
                        if (chunk.length > maxResult - output.size()) {
                            throw new IllegalStateException("Score worker result too large");
                        }
                        output.writeBytes(chunk);
                    })), ignored -> output.toByteArray());
        });
        try {
            var response = pending.get(35, TimeUnit.SECONDS);
            if (response.statusCode() == 422) throw Accounts.failure(HttpStatus.UNPROCESSABLE_ENTITY, "INVALID_SCORE");
            if (response.statusCode() == 504) throw Accounts.failure(HttpStatus.GATEWAY_TIMEOUT, "SCORE_PARSE_TIMEOUT");
            if (response.statusCode() != 200 || response.body().length == 0 || response.body().length > maxResult) {
                throw unavailable();
            }
            return response.body();
        } catch (TimeoutException error) {
            throw Accounts.failure(HttpStatus.GATEWAY_TIMEOUT, "SCORE_PARSE_TIMEOUT");
        } catch (ExecutionException error) {
            if (error.getCause() instanceof java.net.http.HttpTimeoutException) {
                throw Accounts.failure(HttpStatus.GATEWAY_TIMEOUT, "SCORE_PARSE_TIMEOUT");
            }
            throw unavailable();
        } catch (InterruptedException error) {
            Thread.currentThread().interrupt();
            throw unavailable();
        } finally {
            if (!pending.isDone()) pending.cancel(true);
        }
    }

    private byte[] runLocalParser(String format, byte[] score) throws IOException {
        Path directory = Files.createTempDirectory("rhythm-score-");
        Path input = directory.resolve("input." + format);
        Path output = directory.resolve("result.json");
        Process process = null;
        try {
            Files.write(input, score);
            var builder = new ProcessBuilder(Path.of(executable).toAbsolutePath().toString(), input.toString())
                    .directory(Path.of(workingDirectory).toFile())
                    .redirectOutput(output.toFile())
                    .redirectError(ProcessBuilder.Redirect.DISCARD);
            Map<String, String> environment = builder.environment();
            environment.clear();
            String systemRoot = System.getenv("SystemRoot");
            if (systemRoot != null) environment.put("SystemRoot", systemRoot);
            for (String key : Set.of("TEMP", "TMP", "TMPDIR", "HOME", "USERPROFILE")) {
                environment.put(key, directory.toString());
            }
            if (!nodeExecutable.isBlank()) environment.put("BEATPECK_NODE", nodeExecutable);
            process = builder.start();
            if (!process.waitFor(35, TimeUnit.SECONDS)) {
                throw Accounts.failure(HttpStatus.GATEWAY_TIMEOUT, "SCORE_PARSE_TIMEOUT");
            }
            if (process.exitValue() == 65 || process.exitValue() == 66) {
                throw Accounts.failure(HttpStatus.UNPROCESSABLE_ENTITY, "INVALID_SCORE");
            }
            if (process.exitValue() != 0 || Files.size(output) == 0 || Files.size(output) > MAX_RESULT) {
                throw Accounts.failure(HttpStatus.SERVICE_UNAVAILABLE, "SCORE_PARSER_UNAVAILABLE");
            }
            return Files.readAllBytes(output);
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
            throw Accounts.failure(HttpStatus.SERVICE_UNAVAILABLE, "SCORE_PARSER_UNAVAILABLE");
        } catch (IOException error) {
            throw Accounts.failure(HttpStatus.SERVICE_UNAVAILABLE, "SCORE_PARSER_UNAVAILABLE");
        } finally {
            if (process != null && process.isAlive()) {
                process.descendants().forEach(ProcessHandle::destroyForcibly);
                process.destroyForcibly();
            }
            delete(output);
            delete(input);
            delete(directory);
        }
    }

    private static ResponseStatusException unavailable() {
        return Accounts.failure(HttpStatus.SERVICE_UNAVAILABLE, "SCORE_PARSER_UNAVAILABLE");
    }

    private static void delete(Path path) {
        try {
            Files.deleteIfExists(path);
        } catch (IOException error) {
            path.toFile().deleteOnExit();
        }
    }

    @ExceptionHandler(ResponseStatusException.class)
    ProblemDetail handle(ResponseStatusException error) {
        ProblemDetail detail = ProblemDetail.forStatus(error.getStatusCode());
        detail.setProperty("code", error.getReason());
        return detail;
    }
}
