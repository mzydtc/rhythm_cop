package com.rhythmcop.server;

import java.util.List;
import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.http.ProblemDetail;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;

@RestController
@RequestMapping("/v1")
class CloudPracticeApi {
    private final Accounts accounts;
    private final JdbcClient db;

    CloudPracticeApi(Accounts accounts, JdbcClient db) {
        this.accounts = accounts;
        this.db = db;
    }

    record Practice(UUID id, long endedAt, long durationMs, String label, int hits, int onTime) {}
    record History(List<Practice> entries, Long nextBefore, UUID nextId) {}
    record Statistics(long sessions, long durationMs, long hits, long onTime) {}

    @PostMapping("/history/practices")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    @Transactional
    public void save(@RequestHeader(name = "Authorization", required = false) String authorization,
                     @RequestBody Practice practice) {
        String account = authorized(authorization, "history.sync");
        if (practice.id() == null || practice.endedAt() <= 0 || practice.endedAt() > Accounts.now() + 300
                || practice.durationMs() <= 0 || practice.durationMs() > 86400000
                || practice.label() == null || practice.label().isBlank() || practice.label().length() > 160
                || practice.hits() < 0 || practice.onTime() < 0 || practice.onTime() > practice.hits()) {
            throw Accounts.failure(HttpStatus.BAD_REQUEST, "INVALID_PRACTICE");
        }
        int inserted = db.sql("""
                INSERT INTO cloud_practice(account_id,id,ended_at,duration_ms,label,hits,on_time)
                VALUES (?,?,?,?,?,?,?) ON CONFLICT(account_id,id) DO NOTHING
                """).params(account, practice.id().toString(), practice.endedAt(), practice.durationMs(),
                practice.label(), practice.hits(), practice.onTime()).update();
        if (inserted == 1) accounts.consumeQuota(account, "history.sync");
    }

    @GetMapping("/history/practices")
    History history(@RequestHeader(name = "Authorization", required = false) String authorization,
                    @RequestParam(required = false) Long before, @RequestParam(required = false) UUID beforeId) {
        String account = authorized(authorization, "history.sync");
        if ((before == null) != (beforeId == null) || before != null && before <= 0) {
            throw Accounts.failure(HttpStatus.BAD_REQUEST, "INVALID_HISTORY_CURSOR");
        }
        var entries = db.sql("""
                SELECT id,ended_at,duration_ms,label,hits,on_time FROM cloud_practice
                WHERE account_id=? AND (ended_at<? OR (ended_at=? AND id<?))
                ORDER BY ended_at DESC,id DESC LIMIT 51
                """).params(account, before == null ? Long.MAX_VALUE : before,
                before == null ? Long.MAX_VALUE : before, beforeId == null ? "" : beforeId.toString())
                .query((row, index) -> new Practice(UUID.fromString(row.getString("id")), row.getLong("ended_at"),
                        row.getLong("duration_ms"), row.getString("label"), row.getInt("hits"), row.getInt("on_time")))
                .list();
        if (entries.size() <= 50) return new History(entries, null, null);
        Practice last = entries.get(49);
        return new History(entries.subList(0, 50), last.endedAt(), last.id());
    }

    @GetMapping("/statistics/practices")
    Statistics statistics(@RequestHeader(name = "Authorization", required = false) String authorization) {
        String account = authorized(authorization, "statistics.advanced");
        return db.sql("""
                SELECT COUNT(*) AS sessions, COALESCE(SUM(duration_ms),0) AS duration_ms,
                       COALESCE(SUM(hits),0) AS hits, COALESCE(SUM(on_time),0) AS on_time
                FROM cloud_practice WHERE account_id=?
                """).param(account).query((row, index) -> new Statistics(row.getLong("sessions"),
                row.getLong("duration_ms"), row.getLong("hits"), row.getLong("on_time"))).single();
    }

    private String authorized(String authorization, String capability) {
        String account = accounts.session(AccountApi.bearer(authorization)).accountId();
        if (!accounts.capabilities(account).get(capability).enabled()) {
            throw Accounts.failure(HttpStatus.FORBIDDEN, "FEATURE_FORBIDDEN");
        }
        return account;
    }

    @ExceptionHandler(ResponseStatusException.class)
    ProblemDetail handle(ResponseStatusException error) {
        ProblemDetail detail = ProblemDetail.forStatus(error.getStatusCode());
        detail.setProperty("code", error.getReason());
        return detail;
    }
}
