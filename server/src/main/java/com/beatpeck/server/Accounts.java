package com.beatpeck.server;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.time.Instant;
import java.util.Base64;
import java.util.HexFormat;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

@Service
class Accounts {
    private static final SecureRandom RANDOM = new SecureRandom();
    static final List<String> CAPABILITIES = List.of("history.sync", "statistics.advanced", "score.parse");
    private final JdbcClient db;
    private final PasswordEncoder passwords;

    Accounts(JdbcClient db, PasswordEncoder passwords) {
        this.db = db;
        this.passwords = passwords;
    }

    record Registration(String id, String channel, String contact, String state, long createdAt) {
        public String displayContact() {
            int visible = Math.min(3, contact.length());
            return contact.substring(0, visible) + "***";
        }
    }
    record User(String id, String channel, String contact, String passwordHash, boolean enabled) {}
    record Session(String id, String accountId) {}
    record Tokens(String accessToken, String refreshToken, long accessExpiresIn, Workspace workspace) {}
    record Capability(boolean enabled, long expiresAt, Integer dailyLimit, Integer remainingToday) {
        Capability(boolean enabled, long expiresAt) {
            this(enabled, expiresAt, null, null);
        }
    }
    record Workspace(String accountId, String accountStatus, int renewAfterSeconds,
                     int workspaceValidForSeconds, Map<String, Capability> capabilities) {}

    @Transactional
    public Map<String, String> register(String channel, String contact, String password) {
        contact = normalize(channel, contact);
        validatePassword(password);
        // New registrations share their account ID. Legacy tickets had no password.
        String id = id();
        int inserted = db.sql("""
                INSERT INTO accounts(id,channel,contact,password_hash,enabled) VALUES (?,?,?,?,0)
                ON CONFLICT (channel,contact) DO NOTHING
                """).params(id, channel, contact, passwords.encode(password)).update();
        if (inserted != 1) {
            throw failure(HttpStatus.CONFLICT, "ACCOUNT_EXISTS");
        }
        db.sql("""
                INSERT INTO registrations(id,channel,contact,ticket_hash,state,delivery,created_at)
                VALUES (?,?,?,'','PENDING_REVIEW','NONE',?)
                """).params(id, channel, contact, now()).update();
        return Map.of("id", id, "state", "PENDING_REVIEW");
    }

    List<Registration> registrations() {
        return db.sql("""
                SELECT id,channel,contact,state,created_at FROM registrations r
                WHERE state='ACTIVATED' OR EXISTS (SELECT 1 FROM accounts a WHERE a.id=r.id)
                ORDER BY CASE WHEN state='PENDING_REVIEW' THEN 0 ELSE 1 END, created_at DESC, id LIMIT 100
                """).query(Registration.class).list();
    }

    @Transactional
    public void review(String id, boolean approve, String reason, String actor) {
        if (reason != null && reason.length() > 500) {
            throw failure(HttpStatus.BAD_REQUEST, "INVALID_REVIEW_REASON");
        }
        changed(db.sql("""
                UPDATE registrations SET state=?,review_reason=?
                WHERE id=? AND (state='PENDING_REVIEW' OR (state='REJECTED' AND ?=1))
                """).params(approve ? "APPROVED" : "REJECTED", reason == null ? "" : reason,
                        id, approve ? 1 : 0).update());
        changed(db.sql("UPDATE accounts SET enabled=? WHERE id=? AND enabled=0")
                .params(approve ? 1 : 0, id).update());
        audit(actor, approve ? "APPROVE" : "REJECT", id);
    }

    List<User> users() {
        return db.sql("""
                SELECT * FROM accounts a WHERE NOT EXISTS (
                    SELECT 1 FROM registrations r WHERE r.id=a.id AND r.state IN ('PENDING_REVIEW','REJECTED')
                ) ORDER BY contact LIMIT 100
                """).query(User.class).list();
    }

    List<Map<String, Object>> auditLog() {
        return db.sql("SELECT actor,action,target,occurred_at FROM admin_audit ORDER BY occurred_at DESC,id LIMIT 100")
                .query().listOfRows();
    }

    @Transactional
    public void accountStatus(String id, boolean enabled, String actor) {
        changed(db.sql("""
                UPDATE accounts SET enabled=? WHERE id=? AND NOT EXISTS (
                    SELECT 1 FROM registrations r WHERE r.id=accounts.id AND r.state IN ('PENDING_REVIEW','REJECTED')
                )
                """).params(enabled ? 1 : 0, id).update());
        if (!enabled) {
            db.sql("DELETE FROM device_sessions WHERE account_id=?").param(id).update();
        }
        audit(actor, enabled ? "ENABLE_ACCOUNT" : "DISABLE_ACCOUNT", id);
    }

    @Transactional
    public void grant(String id, String capability, boolean enabled, int days, String actor) {
        if (!CAPABILITIES.contains(capability) || days < 0 || days > 365) {
            throw failure(HttpStatus.BAD_REQUEST, "INVALID_ENTITLEMENT");
        }
        db.sql("""
                INSERT INTO entitlements(account_id,capability,enabled,expires_at) VALUES (?,?,?,?)
                ON CONFLICT (account_id,capability) DO UPDATE
                SET enabled=excluded.enabled,expires_at=excluded.expires_at
                """).params(id, capability, enabled ? 1 : 0, days == 0 ? 0 : now() + days * 86400L).update();
        audit(actor, "UPDATE_ENTITLEMENT", id);
    }

    Tokens login(String channel, String contact, String password) {
        String normalized = normalize(channel, contact);
        User user = db.sql("SELECT * FROM accounts WHERE channel=? AND contact=?")
                .params(channel, normalized).query(User.class).optional()
                .orElseThrow(() -> failure(HttpStatus.UNAUTHORIZED, "INVALID_CREDENTIALS"));
        if (password == null || password.getBytes(StandardCharsets.UTF_8).length > 72
                || !passwords.matches(password, user.passwordHash())) {
            throw failure(HttpStatus.UNAUTHORIZED, "INVALID_CREDENTIALS");
        }
        if (!user.enabled()) {
            String state = db.sql("SELECT state FROM registrations WHERE id=?")
                    .param(user.id()).query(String.class).optional().orElse("");
            throw failure(HttpStatus.FORBIDDEN, switch (state) {
                case "PENDING_REVIEW" -> "PENDING_REVIEW";
                case "REJECTED" -> "REGISTRATION_REJECTED";
                default -> "ACCOUNT_DISABLED";
            });
        }
        String access = token();
        String refresh = token();
        changed(db.sql("""
                INSERT INTO device_sessions(id,account_id,access_hash,refresh_hash,access_expires,refresh_expires)
                SELECT ?,id,?,?,?,? FROM accounts WHERE id=? AND enabled=1
                """).params(id(), hash(access), hash(refresh), now() + 900, now() + 30 * 86400,
                        user.id()).update());
        return new Tokens(access, refresh, 900, workspace(user.id()));
    }

    @Transactional
    public Tokens refresh(String presented) {
        String access = token();
        String refresh = token();
        int updated = db.sql("""
                UPDATE device_sessions SET access_hash=?,refresh_hash=?,access_expires=?
                WHERE refresh_hash=? AND refresh_expires>? AND
                EXISTS (SELECT 1 FROM accounts WHERE id=device_sessions.account_id AND enabled=1)
                """).params(hash(access), hash(refresh), now() + 900, hash(presented), now()).update();
        if (updated != 1) {
            throw failure(HttpStatus.UNAUTHORIZED, "SESSION_REVOKED");
        }
        return new Tokens(access, refresh, 900, workspace(session(access).accountId()));
    }

    Session session(String access) {
        return db.sql("""
                SELECT s.id,s.account_id FROM device_sessions s JOIN accounts a ON a.id=s.account_id
                WHERE s.access_hash=? AND s.access_expires>? AND a.enabled=1
                """).params(hash(access), now()).query(Session.class).optional()
                .orElseThrow(() -> failure(HttpStatus.UNAUTHORIZED, "SESSION_INVALID"));
    }

    void logout(String access) {
        db.sql("DELETE FROM device_sessions WHERE access_hash=?").param(hash(access)).update();
    }

    Workspace workspace(String accountId) {
        return new Workspace(accountId, "ACTIVE", 60, 180, capabilities(accountId));
    }

    Map<String, Capability> capabilities(String accountId) {
        Map<String, Capability> capabilities = defaults();
        db.sql("""
                SELECT r.capability,r.enabled,r.daily_limit FROM group_rules r
                JOIN group_members m ON m.group_id=r.group_id WHERE m.account_id=?
                """).param(accountId).query((rs, index) -> {
            capabilities.put(rs.getString(1), new Capability(rs.getBoolean(2), 0, rs.getInt(3), null));
            return rs.getString(1);
        }).list();
        db.sql("""
                SELECT capability,enabled,expires_at FROM entitlements
                WHERE account_id=? AND (expires_at=0 OR expires_at>?)
                """).params(accountId, now()).query((rs, index) -> {
                    String key = rs.getString(1);
                    capabilities.put(key, new Capability(rs.getBoolean(2), rs.getLong(3), capabilities.get(key).dailyLimit(), null));
                    return rs.getString(1);
                }).list();
        db.sql("SELECT capability,daily_limit FROM user_quotas WHERE account_id=?").param(accountId)
                .query((rs, index) -> {
                    String key = rs.getString(1);
                    Capability current = capabilities.get(key);
                    capabilities.put(key, new Capability(current.enabled(), current.expiresAt(), rs.getInt(2), null));
                    return key;
                }).list();
        Map<String, Integer> used = new java.util.HashMap<>();
        db.sql("SELECT capability,used FROM quota_usage WHERE account_id=? AND usage_day=?")
                .params(accountId, now() / 86400).query((rs, index) -> {
                    used.put(rs.getString(1), rs.getInt(2));
                    return rs.getString(1);
                }).list();
        capabilities.replaceAll((key, value) -> value.dailyLimit() == null ? value :
                new Capability(value.enabled(), value.expiresAt(), value.dailyLimit(),
                        Math.max(0, value.dailyLimit() - used.getOrDefault(key, 0))));
        return capabilities;
    }

    // Call inside the same transaction that creates an authorized job or other billable operation.
    @Transactional(propagation = org.springframework.transaction.annotation.Propagation.MANDATORY)
    public void consumeQuota(String accountId, String capability) {
        Capability rule = capabilities(accountId).get(capability);
        if (rule == null || !rule.enabled()) {
            throw failure(HttpStatus.FORBIDDEN, "FEATURE_FORBIDDEN");
        }
        if (rule.dailyLimit() == null) {
            return;
        }
        if (rule.dailyLimit() == 0 || db.sql("""
                INSERT INTO quota_usage(account_id,capability,usage_day,used) VALUES (?,?,?,1)
                ON CONFLICT (account_id,capability,usage_day) DO UPDATE SET used=quota_usage.used+1
                WHERE quota_usage.used<?
                """).params(accountId, capability, now() / 86400, rule.dailyLimit()).update() != 1) {
            throw failure(HttpStatus.TOO_MANY_REQUESTS, "QUOTA_EXHAUSTED");
        }
    }

    Map<String, Capability> defaults() {
        Map<String, Capability> result = new java.util.LinkedHashMap<>();
        for (String capability : CAPABILITIES) {
            result.put(capability, new Capability(false, 0));
        }
        db.sql("SELECT capability,enabled FROM default_entitlements").query((rs, index) -> {
            result.put(rs.getString(1), new Capability(rs.getBoolean(2), 0));
            return rs.getString(1);
        }).list();
        return result;
    }

    @Transactional
    public void grantDefault(String capability, boolean enabled, String actor) {
        if (!CAPABILITIES.contains(capability)) {
            throw failure(HttpStatus.BAD_REQUEST, "INVALID_ENTITLEMENT");
        }
        db.sql("""
                INSERT INTO default_entitlements(capability,enabled) VALUES (?,?)
                ON CONFLICT (capability) DO UPDATE SET enabled=excluded.enabled
                """).params(capability, enabled ? 1 : 0).update();
        audit(actor, "UPDATE_DEFAULT_ENTITLEMENT", capability);
    }

    @Transactional
    public void clearGrant(String id, String capability, String actor) {
        if (!CAPABILITIES.contains(capability)) {
            throw failure(HttpStatus.BAD_REQUEST, "INVALID_ENTITLEMENT");
        }
        db.sql("DELETE FROM entitlements WHERE account_id=? AND capability=?").params(id, capability).update();
        audit(actor, "CLEAR_ENTITLEMENT", id);
    }

    void limit(String key, int maximum) {
        long window = now() / 900;
        int allowed = db.sql("""
                INSERT INTO rate_limits(rate_key,window_number,hits) VALUES (?,?,1)
                ON CONFLICT (rate_key) DO UPDATE SET window_number=excluded.window_number,
                    hits=CASE WHEN rate_limits.window_number=excluded.window_number
                        THEN rate_limits.hits+1 ELSE 1 END
                WHERE rate_limits.window_number<>excluded.window_number OR rate_limits.hits<?
                """).params(key, window, maximum).update();
        if (allowed != 1) {
            throw failure(HttpStatus.TOO_MANY_REQUESTS, "RATE_LIMITED");
        }
    }

    void audit(String actor, String action, String target) {
        db.sql("INSERT INTO admin_audit(id,actor,action,target,occurred_at) VALUES (?,?,?,?,?)")
                .params(id(), actor, action, target, now()).update();
    }

    static void validatePassword(String password) {
        if (password == null || password.length() < 12 || password.getBytes(StandardCharsets.UTF_8).length > 72) {
            throw failure(HttpStatus.BAD_REQUEST, "INVALID_PASSWORD");
        }
    }

    private static String normalize(String channel, String contact) {
        if (contact != null && contact.length() <= 254) {
            String value = contact.strip();
            if ("EMAIL".equals(channel) && value.matches("[^\\s@]+@[^\\s@]+\\.[^\\s@]+")) {
                return value.toLowerCase(Locale.ROOT);
            }
            if ("SMS".equals(channel) && value.matches("\\+861[0-9]{10}")) {
                return value;
            }
        }
        throw failure(HttpStatus.BAD_REQUEST, "INVALID_CONTACT");
    }

    private static String token() {
        byte[] bytes = new byte[32];
        RANDOM.nextBytes(bytes);
        return Base64.getUrlEncoder().withoutPadding().encodeToString(bytes);
    }

    private static String hash(String value) {
        if (value == null || value.length() != 43) {
            throw failure(HttpStatus.UNAUTHORIZED, "INVALID_TOKEN");
        }
        try {
            return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256")
                    .digest(value.getBytes(StandardCharsets.UTF_8)));
        } catch (java.security.GeneralSecurityException error) {
            throw new IllegalStateException(error);
        }
    }

    private static void changed(int count) {
        if (count != 1) {
            throw failure(HttpStatus.CONFLICT, "STATE_CONFLICT");
        }
    }

    static String id() { return UUID.randomUUID().toString(); }
    static long now() { return Instant.now().getEpochSecond(); }
    static ResponseStatusException failure(HttpStatus status, String code) {
        return new ResponseStatusException(status, code);
    }
}
