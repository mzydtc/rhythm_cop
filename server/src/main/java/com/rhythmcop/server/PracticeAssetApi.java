package com.rhythmcop.server;

import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Base64;
import java.util.HexFormat;
import java.util.List;
import java.util.HashMap;
import java.util.Map;
import java.time.Duration;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ProblemDetail;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.transaction.support.TransactionTemplate;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;

@RestController
@RequestMapping("/v1/assets/{kind}/{scope}")
class PracticeAssetApi {
    private static final int MAX_FILE = 32 * 1024 * 1024;
    private static final long MAX_ACCOUNT = 512L * 1024 * 1024;
    private static final int MAX_OBJECTS = 5000;
    private final Map<String, Integer> active = new HashMap<>();
    private int transfers;
    private final Accounts accounts;
    private final JdbcClient db;
    private final TransactionTemplate transactions;

    PracticeAssetApi(Accounts accounts, JdbcClient db, TransactionTemplate transactions) {
        this.accounts = accounts;
        this.db = db;
        this.transactions = transactions;
    }

    record Entry(String id, String digest, long size, String summary) {}
    record Page(List<Entry> entries, String next) {}
    record Content(String digest, byte[] bytes) {}

    @GetMapping
    Page list(@PathVariable String kind, @PathVariable String scope,
              @RequestParam(defaultValue = "") String after,
              @RequestHeader(name = "Authorization", required = false) String authorization) {
        String account = account(authorization, kind, scope);
        accounts.limit("asset-list:" + account, 3000);
        if (!after.isEmpty()) validateId(kind, after);
        var rows = db.sql("""
                SELECT id,digest,size_bytes,summary FROM practice_asset
                WHERE account_id=? AND kind=? AND scope_id=? AND id>? ORDER BY id LIMIT 101
                """).params(account, kind, scope, after).query((row, index) ->
                new Entry(row.getString(1), row.getString(2), row.getLong(3), row.getString(4))).list();
        return rows.size() > 100 ? new Page(rows.subList(0, 100), rows.get(99).id()) : new Page(rows, null);
    }

    @GetMapping("/{id}")
    void download(@PathVariable String kind, @PathVariable String scope, @PathVariable String id,
                  @RequestHeader(name = "Authorization", required = false) String authorization,
                  HttpServletResponse response) throws IOException {
        String account = account(authorization, kind, scope);
        validateId(kind, id);
        accounts.limit("asset-download:" + account, 600);
        acquire(account);
        try {
            var content = db.sql("""
                SELECT digest,content FROM practice_asset WHERE account_id=? AND kind=? AND scope_id=? AND id=?
                """).params(account, kind, scope, id).query((row, index) ->
                new Content(row.getString(1), row.getBytes(2))).optional()
                .orElseThrow(() -> Accounts.failure(HttpStatus.NOT_FOUND, "ASSET_NOT_FOUND"));
            response.setContentType(MediaType.APPLICATION_OCTET_STREAM_VALUE);
            response.setHeader("ETag", "\"" + content.digest() + "\"");
            response.setContentLength(content.bytes().length);
            response.getOutputStream().write(content.bytes());
            response.flushBuffer();
        } finally {
            release(account);
        }
    }

    @PutMapping(path = "/{id}", consumes = MediaType.APPLICATION_OCTET_STREAM_VALUE)
    Entry upload(@PathVariable String kind, @PathVariable String scope, @PathVariable String id,
                 @RequestHeader(name = "Authorization", required = false) String authorization,
                 @RequestHeader(name = "X-Asset-Base", defaultValue = "") String base,
                 @RequestHeader(name = "X-Asset-Summary", required = false) String encodedSummary,
                 HttpServletRequest request) throws IOException {
        String account = account(authorization, kind, scope);
        validateId(kind, id);
        if (!base.isEmpty() && !base.matches("[a-f0-9]{64}")) throw invalid();
        String summary = null;
        if (encodedSummary != null) {
            if (!kind.equals("recording") || encodedSummary.length() > 4096) throw invalid();
            try {
                summary = new String(Base64.getUrlDecoder().decode(encodedSummary), StandardCharsets.UTF_8);
            } catch (IllegalArgumentException error) {
                throw invalid();
            }
        }
        int limit = kind.equals("progress") ? 2 * 1024 * 1024 : MAX_FILE;
        accounts.limit("asset-upload:" + account, 600);
        acquire(account);
        try {
            byte[] bytes = BoundedUpload.read(request, limit, Duration.ofSeconds(60), "ASSET_TOO_LARGE");
            account(authorization, kind, scope);
            return store(account, kind, scope, id, base, summary, bytes);
        } finally {
            release(account);
        }
    }

    private Entry store(String account, String kind, String scope, String id, String base, String summary, byte[] bytes) {
        if (bytes.length == 0) throw invalid();
        String digest = digest(bytes);
        var entry = new Entry(id, digest, bytes.length, summary);
        return transactions.execute(status -> {
            // The first write obtains the account storage lock in both databases.
            db.sql("""
                    INSERT INTO practice_storage(account_id,size_bytes) VALUES (?,0)
                    ON CONFLICT(account_id) DO NOTHING
                    """).param(account).update();
            db.sql("UPDATE practice_storage SET size_bytes=size_bytes WHERE account_id=?").param(account).update();
            var previous = db.sql("""
                    SELECT id,digest,size_bytes,summary FROM practice_asset
                    WHERE account_id=? AND kind=? AND scope_id=? AND id=?
                    """).params(account, kind, scope, id).query((row, index) ->
                    new Entry(row.getString(1), row.getString(2), row.getLong(3), row.getString(4))).optional();
            if (previous.isPresent() && previous.get().digest().equals(digest)) return previous.get();
            if (previous.isPresent() && (!kind.equals("score") || !previous.get().digest().equals(base))
                    || previous.isEmpty() && !base.isEmpty()) {
                throw Accounts.failure(HttpStatus.CONFLICT, "ASSET_CHANGED");
            }
            if (previous.isEmpty() && db.sql("SELECT COUNT(*) FROM practice_asset WHERE account_id=?")
                    .param(account).query(Long.class).single() >= MAX_OBJECTS) {
                throw Accounts.failure(HttpStatus.CONFLICT, "CLOUD_OBJECT_LIMIT");
            }
            long delta = bytes.length - previous.map(Entry::size).orElse(0L);
            if (db.sql("""
                    UPDATE practice_storage SET size_bytes=size_bytes+?
                    WHERE account_id=? AND size_bytes+?<=?
                    """).params(delta, account, delta, MAX_ACCOUNT).update() != 1) {
                throw Accounts.failure(HttpStatus.CONFLICT, "CLOUD_STORAGE_FULL");
            }
            db.sql("""
                    INSERT INTO practice_asset(account_id,kind,scope_id,id,digest,size_bytes,summary,content)
                    VALUES (?,?,?,?,?,?,?,?)
                    ON CONFLICT(account_id,kind,scope_id,id) DO UPDATE SET
                    digest=excluded.digest,size_bytes=excluded.size_bytes,summary=excluded.summary,content=excluded.content
                    """).params(account, kind, scope, id, digest, bytes.length, entry.summary(), bytes).update();
            return entry;
        });
    }

    private synchronized void acquire(String account) {
        int current = active.getOrDefault(account, 0);
        if (transfers >= 4 || current >= 2) {
            throw Accounts.failure(HttpStatus.TOO_MANY_REQUESTS, "ASSET_TRANSFER_BUSY");
        }
        active.put(account, current + 1);
        transfers++;
    }

    private synchronized void release(String account) {
        active.computeIfPresent(account, (key, count) -> count == 1 ? null : count - 1);
        transfers--;
    }

    private String account(String authorization, String kind, String scope) {
        String account = accounts.session(AccountApi.bearer(authorization)).accountId();
        String capability = switch (kind) {
            case "recording" -> "history.sync";
            case "score" -> "score.parse";
            case "progress" -> null;
            default -> throw invalid();
        };
        if (!scope.matches("[a-zA-Z0-9-]{1,80}") || kind.equals("recording") && !scope.equals("all")) throw invalid();
        if (capability != null && !accounts.capabilities(account).get(capability).enabled()) {
            throw Accounts.failure(HttpStatus.FORBIDDEN, "FEATURE_FORBIDDEN");
        }
        return account;
    }

    private static void validateId(String kind, String id) {
        String pattern = switch (kind) {
            case "recording" -> "take-(?:\\.pending-)?[a-zA-Z0-9-]{1,80}";
            case "score" -> "files";
            default -> "session-(?:\\.pending-)?[a-zA-Z0-9-]{1,80}\\.json";
        };
        if (!id.matches(pattern)) throw invalid();
    }

    private static String digest(byte[] bytes) {
        try {
            return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes));
        } catch (NoSuchAlgorithmException error) {
            throw new IllegalStateException(error);
        }
    }

    private static ResponseStatusException invalid() {
        return Accounts.failure(HttpStatus.BAD_REQUEST, "INVALID_ASSET");
    }

    @ExceptionHandler(ResponseStatusException.class)
    ProblemDetail handle(ResponseStatusException error) {
        ProblemDetail detail = ProblemDetail.forStatus(error.getStatusCode());
        detail.setProperty("code", error.getReason());
        return detail;
    }
}
