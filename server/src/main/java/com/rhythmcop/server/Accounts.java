package com.rhythmcop.server;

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
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.mail.SimpleMailMessage;
import org.springframework.mail.javamail.JavaMailSender;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.support.TransactionTemplate;
import org.springframework.web.server.ResponseStatusException;

@Service
class Accounts {
    private static final SecureRandom RANDOM = new SecureRandom();
    static final List<String> CAPABILITIES = List.of("history.sync", "statistics.advanced", "score.parse");
    private final JdbcClient db;
    private final TransactionTemplate transactions;
    private final PasswordEncoder passwords;
    private final ObjectProvider<JavaMailSender> mail;
    private final boolean simulated;
    private final String sender;
    private final String codeSecret;

    Accounts(JdbcClient db, TransactionTemplate transactions, PasswordEncoder passwords,
             ObjectProvider<JavaMailSender> mail,
             @Value("${rhythm.simulated-delivery}") boolean simulated,
             @Value("${RHYTHM_EMAIL_FROM:}") String sender,
             @Value("${RHYTHM_CODE_SECRET:${RHYTHM_ADMIN_PASSWORD}}") String codeSecret) {
        this.db = db;
        this.transactions = transactions;
        this.passwords = passwords;
        this.mail = mail;
        this.simulated = simulated;
        this.sender = sender;
        this.codeSecret = codeSecret;
    }

    record Registration(String id, String channel, String contact, String state, String delivery,
                        long codeExpires, long readyUntil, String ticketHash, String codeHash,
                        long createdAt) {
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
    record Delivery(String state, String testCode) {}

    Map<String, String> register(String channel, String contact) {
        contact = normalize(channel, contact);
        if (!simulated && "SMS".equals(channel)) {
            throw failure(HttpStatus.SERVICE_UNAVAILABLE, "SMS_UNAVAILABLE");
        }
        String id = id();
        String ticket = token();
        db.sql("""
                INSERT INTO registrations(id,channel,contact,ticket_hash,state,delivery,created_at)
                VALUES (?,?,?,?,'PENDING_REVIEW','NOT_SENT',?)
                """).params(id, channel, contact, hash(ticket), now()).update();
        return Map.of("id", id, "registrationToken", ticket, "state", "PENDING_REVIEW");
    }

    List<Registration> registrations() {
        return db.sql("SELECT * FROM registrations ORDER BY created_at DESC, id LIMIT 100")
                .query(Registration.class).list();
    }

    Registration registration(String id) {
        return db.sql("SELECT * FROM registrations WHERE id=?").param(id).query(Registration.class)
                .optional().orElseThrow(() -> failure(HttpStatus.NOT_FOUND, "REGISTRATION_NOT_FOUND"));
    }

    Registration registration(String id, String ticket) {
        Registration row = registration(id);
        if (!matches(row.ticketHash(), hash(ticket))) {
            throw failure(HttpStatus.NOT_FOUND, "REGISTRATION_NOT_FOUND");
        }
        if (row.createdAt() + 7 * 86400 < now()) {
            throw failure(HttpStatus.GONE, "REGISTRATION_EXPIRED");
        }
        return row;
    }

    void ready(String id, String ticket) {
        registration(id, ticket);
        changed(db.sql("UPDATE registrations SET ready_until=? WHERE id=? AND state='APPROVED'")
                .params(now() + 600, id).update());
    }

    @Transactional
    public void review(String id, boolean approve, String reason, String actor) {
        if (reason == null || reason.length() > 500) {
            throw failure(HttpStatus.BAD_REQUEST, "INVALID_REVIEW_REASON");
        }
        changed(db.sql("""
                UPDATE registrations SET state=?,review_reason=?
                WHERE id=? AND state='PENDING_REVIEW' AND created_at>=?
                """).params(approve ? "APPROVED" : "REJECTED", reason, id, now() - 7 * 86400).update());
        audit(actor, approve ? "APPROVE" : "REJECT", id);
    }

    Delivery send(String id, String operation, String actor) {
        Registration row = registration(id);
        JavaMailSender provider = simulated ? null : mail.getIfAvailable();
        if (!simulated && (!"EMAIL".equals(row.channel()) || provider == null || sender.isBlank())) {
            throw failure(HttpStatus.SERVICE_UNAVAILABLE, "DELIVERY_UNCONFIGURED");
        }
        String code = String.format(Locale.ROOT, "%06d", RANDOM.nextInt(1000000));
        long started = now();
        Boolean reserved = transactions.execute(status -> {
            int inserted = db.sql("""
                    INSERT INTO send_operations(operation_id,registration_id,state)
                    VALUES (?,?,'SENDING') ON CONFLICT (operation_id) DO NOTHING
                    """).params(operation, id).update();
            if (inserted == 0) {
                return false;
            }
            int updated = db.sql("""
                    UPDATE registrations SET delivery='SENDING',delivery_operation=?,code_hash=?,
                        code_expires=?,last_send=?,attempts=0
                    WHERE id=? AND state='APPROVED' AND created_at>=?
                      AND (delivery_operation IS NULL OR delivery_operation<>?)
                      AND (delivery NOT IN ('SENDING','UNKNOWN') OR code_expires<=?)
                      AND last_send<=?
                    """).params(operation, codeHash(id, code), started + 300, started, id,
                            started - 7 * 86400, operation, started, started - 60).update();
            if (updated == 1) {
                audit(actor, "SEND_CODE", id);
            } else {
                status.setRollbackOnly();
            }
            return updated == 1;
        });
        if (!Boolean.TRUE.equals(reserved)) {
            String previous = db.sql("SELECT state FROM send_operations WHERE operation_id=? AND registration_id=?")
                    .params(operation, id).query(String.class).optional().orElseGet(() -> registration(id).delivery());
            return new Delivery(previous, null);
        }
        String state = "SENT";
        try {
            if (provider != null) {
                SimpleMailMessage message = new SimpleMailMessage();
                message.setFrom(sender);
                message.setTo(row.contact());
                message.setSubject("Rhythm Cop registration code");
                message.setText("Your verification code is " + code + ". It expires in 5 minutes.");
                provider.send(message);
            }
        } catch (RuntimeException error) {
            state = "UNKNOWN";
        }
        String deliveryState = state;
        transactions.executeWithoutResult(status -> {
            db.sql("UPDATE registrations SET delivery=? WHERE id=? AND delivery_operation=?")
                    .params(deliveryState, id, operation).update();
            db.sql("UPDATE send_operations SET state=? WHERE operation_id=?")
                    .params(deliveryState, operation).update();
        });
        return new Delivery(deliveryState, simulated ? code : null);
    }

    @Transactional(noRollbackFor = ResponseStatusException.class)
    public void activate(String id, String ticket, String code, String password) {
        validatePassword(password);
        if (code == null || !code.matches("[0-9]{6}")) {
            throw failure(HttpStatus.BAD_REQUEST, "INVALID_CODE");
        }
        int attempt = db.sql("""
                UPDATE registrations SET attempts=attempts+1 WHERE id=? AND ticket_hash=?
                AND state='APPROVED' AND delivery IN ('SENT','UNKNOWN') AND code_expires>?
                AND attempts<5 AND created_at>=?
                """).params(id, hash(ticket), now(), now() - 7 * 86400).update();
        if (attempt != 1) {
            Registration row = registration(id, ticket);
            if ("ACTIVATED".equals(row.state())) {
                return;
            }
            throw failure(HttpStatus.CONFLICT, "CODE_UNAVAILABLE");
        }
        Registration row = registration(id, ticket);
        if (!matches(row.codeHash(), codeHash(id, code))) {
            throw failure(HttpStatus.UNPROCESSABLE_ENTITY, "INVALID_CODE");
        }
        int inserted = db.sql("""
                INSERT INTO accounts(id,channel,contact,password_hash) VALUES (?,?,?,?)
                ON CONFLICT (channel,contact) DO NOTHING
                """).params(id(), row.channel(), row.contact(), passwords.encode(password)).update();
        changed(inserted);
        db.sql("UPDATE registrations SET state='ACTIVATED',code_hash=NULL WHERE id=?").param(id).update();
    }

    List<User> users() {
        return db.sql("SELECT * FROM accounts ORDER BY contact LIMIT 100").query(User.class).list();
    }

    List<Map<String, Object>> auditLog() {
        return db.sql("SELECT actor,action,target,occurred_at FROM admin_audit ORDER BY occurred_at DESC,id LIMIT 100")
                .query().listOfRows();
    }

    @Transactional
    public void accountStatus(String id, boolean enabled, String actor) {
        changed(db.sql("UPDATE accounts SET enabled=? WHERE id=?").params(enabled ? 1 : 0, id).update());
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
            throw failure(HttpStatus.FORBIDDEN, "ACCOUNT_DISABLED");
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

    private String codeHash(String id, String code) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(codeSecret.getBytes(StandardCharsets.UTF_8), "HmacSHA256"));
            return HexFormat.of().formatHex(mac.doFinal((id + ":" + code).getBytes(StandardCharsets.UTF_8)));
        } catch (java.security.GeneralSecurityException error) {
            throw new IllegalStateException(error);
        }
    }

    private static boolean matches(String a, String b) {
        return a != null && MessageDigest.isEqual(a.getBytes(StandardCharsets.US_ASCII),
                b.getBytes(StandardCharsets.US_ASCII));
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
