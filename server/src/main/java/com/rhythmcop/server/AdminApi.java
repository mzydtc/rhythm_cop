package com.rhythmcop.server;

import java.security.Principal;
import java.util.Map;
import java.util.UUID;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpSession;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.http.ProblemDetail;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.security.web.csrf.CsrfToken;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;

@RestController
@RequestMapping("/admin")
class AdminApi {
    private final Accounts accounts;
    private final AdminMfa mfa;
    private final JdbcClient db;
    private final boolean simulated;

    AdminApi(Accounts accounts, AdminMfa mfa, JdbcClient db,
             @Value("${rhythm.simulated-delivery}") boolean simulated) {
        this.accounts = accounts;
        this.mfa = mfa;
        this.db = db;
        this.simulated = simulated;
    }

    record Review(boolean approve, String reason) {}
    record Send(UUID operation) {}
    record Status(boolean enabled) {}
    record Rule(String capability, boolean enabled, int days) {}
    record Name(String name) {}
    record Membership(String groupId) {}
    record Quota(Integer dailyLimit) {}
    record GroupRule(boolean enabled, int dailyLimit) {}
    record Code(String code) {}
    record Enrollment(String bootstrapToken) {}

    @GetMapping("/csrf")
    Map<String, String> csrf(CsrfToken token) {
        return Map.of("token", token.getToken(), "header", token.getHeaderName());
    }

    @GetMapping("/mfa/status")
    Map<String, Boolean> mfaStatus(Principal user, HttpSession session) {
        return Map.of("enrolled", mfa.enrolled(user.getName()),
                "verified", user.getName().equals(session.getAttribute("MFA_ADMIN")));
    }

    @PostMapping("/mfa/enroll")
    Map<String, String> enroll(@RequestBody Enrollment input, Principal user, HttpSession session) {
        return Map.of("secret", mfa.enroll(user.getName(), session, input.bootstrapToken()));
    }

    @PostMapping("/mfa/verify")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void verify(@RequestBody Code input, Principal user, HttpServletRequest request) {
        mfa.verify(user.getName(), input.code(), request);
    }

    @GetMapping("/api/dashboard")
    Map<String, Object> dashboard() {
        var registrations = accounts.registrations().stream().map(row -> Map.of(
                "id", row.id(), "channel", row.channel(), "contact", row.displayContact(),
                "state", row.state(), "delivery", row.delivery(), "createdAt", row.createdAt(),
                "ready", row.readyUntil() > Accounts.now(), "codeExpires", row.codeExpires())).toList();
        Map<String, String> members = new java.util.HashMap<>();
        db.sql("SELECT account_id,group_id FROM group_members").query((rs, i) -> {
            members.put(rs.getString(1), rs.getString(2));
            return rs.getString(1);
        }).list();
        var users = accounts.users().stream().map(row -> Map.of(
                "id", row.id(), "channel", row.channel(), "contact", row.contact(), "enabled", row.enabled(),
                "groupId", members.getOrDefault(row.id(), ""), "entitlements", accounts.capabilities(row.id()))).toList();
        return Map.of("registrations", registrations, "users", users, "audit", accounts.auditLog(),
                "defaults", accounts.defaults(), "simulated", simulated,
                "groups", db.sql("SELECT id,name FROM user_groups ORDER BY name").query().listOfRows(),
                "groupRules", db.sql("SELECT group_id,capability,enabled,daily_limit FROM group_rules").query().listOfRows());
    }

    @PostMapping("/api/registrations/{id}/review")
    void review(@PathVariable String id, @RequestBody Review input, Principal admin) {
        accounts.review(id, input.approve(), input.reason(), admin.getName());
    }

    @PostMapping("/api/registrations/{id}/send-code")
    Accounts.Delivery send(@PathVariable String id, @RequestBody Send input, Principal admin) {
        if (input.operation() == null) {
            throw Accounts.failure(HttpStatus.BAD_REQUEST, "INVALID_OPERATION");
        }
        return accounts.send(id, input.operation().toString(), admin.getName());
    }

    @PostMapping("/api/users/{id}/status")
    void status(@PathVariable String id, @RequestBody Status input, Principal admin) {
        accounts.accountStatus(id, input.enabled(), admin.getName());
    }

    @DeleteMapping("/api/users/{id}/sessions")
    @Transactional
    public void revoke(@PathVariable String id, Principal admin) {
        requireAccount(id);
        db.sql("DELETE FROM device_sessions WHERE account_id=?").param(id).update();
        accounts.audit(admin.getName(), "REVOKE_SESSIONS", id);
    }

    @PostMapping("/api/users/{id}/entitlements")
    void grant(@PathVariable String id, @RequestBody Rule input, Principal admin) {
        requireAccount(id);
        accounts.grant(id, input.capability(), input.enabled(), input.days(), admin.getName());
    }

    @DeleteMapping("/api/users/{id}/entitlements/{capability}")
    void clear(@PathVariable String id, @PathVariable String capability, Principal admin) {
        accounts.clearGrant(id, capability, admin.getName());
    }

    @PutMapping("/api/defaults/{capability}")
    void defaults(@PathVariable String capability, @RequestBody Status input, Principal admin) {
        accounts.grantDefault(capability, input.enabled(), admin.getName());
    }

    @PostMapping("/api/groups")
    @Transactional
    public Map<String, String> group(@RequestBody Name input, Principal admin) {
        String id = Accounts.id();
        String name = groupName(input.name());
        if (db.sql("INSERT INTO user_groups(id,name) VALUES (?,?) ON CONFLICT(name) DO NOTHING")
                .params(id, name).update() != 1) {
            throw Accounts.failure(HttpStatus.CONFLICT, "GROUP_NAME_EXISTS");
        }
        accounts.audit(admin.getName(), "CREATE_GROUP", id);
        return Map.of("id", id, "name", name);
    }

    @PutMapping("/api/groups/{id}")
    @Transactional
    public void rename(@PathVariable String id, @RequestBody Name input, Principal admin) {
        requireGroup(id);
        try {
            db.sql("UPDATE user_groups SET name=? WHERE id=?").params(groupName(input.name()), id).update();
        } catch (org.springframework.dao.DataIntegrityViolationException error) {
            throw Accounts.failure(HttpStatus.CONFLICT, "GROUP_NAME_EXISTS");
        }
        accounts.audit(admin.getName(), "RENAME_GROUP", id);
    }

    @DeleteMapping("/api/groups/{id}")
    @Transactional
    public void deleteGroup(@PathVariable String id, Principal admin) {
        requireGroup(id);
        db.sql("DELETE FROM user_groups WHERE id=?").param(id).update();
        accounts.audit(admin.getName(), "DELETE_GROUP", id);
    }

    @PutMapping("/api/users/{id}/group")
    @Transactional
    public void assign(@PathVariable String id, @RequestBody Membership input, Principal admin) {
        requireAccount(id);
        if (input.groupId() == null || input.groupId().isBlank()) {
            db.sql("DELETE FROM group_members WHERE account_id=?").param(id).update();
        } else {
            requireGroup(input.groupId());
            db.sql("""
                    INSERT INTO group_members(account_id,group_id) VALUES (?,?)
                    ON CONFLICT(account_id) DO UPDATE SET group_id=excluded.group_id
                    """).params(id, input.groupId()).update();
        }
        accounts.audit(admin.getName(), "ASSIGN_GROUP", id);
    }

    @PutMapping("/api/groups/{id}/rules/{capability}")
    @Transactional
    public void groupRule(@PathVariable String id, @PathVariable String capability,
                          @RequestBody GroupRule input, Principal admin) {
        requireGroup(id);
        validate(capability, input.dailyLimit());
        db.sql("""
                INSERT INTO group_rules(group_id,capability,enabled,daily_limit) VALUES (?,?,?,?)
                ON CONFLICT(group_id,capability) DO UPDATE SET enabled=excluded.enabled,daily_limit=excluded.daily_limit
                """).params(id, capability, input.enabled() ? 1 : 0, input.dailyLimit()).update();
        accounts.audit(admin.getName(), "UPDATE_GROUP_RULE", id);
    }

    @DeleteMapping("/api/groups/{id}/rules/{capability}")
    @Transactional
    public void removeGroupRule(@PathVariable String id, @PathVariable String capability, Principal admin) {
        requireGroup(id);
        validate(capability, 0);
        db.sql("DELETE FROM group_rules WHERE group_id=? AND capability=?").params(id, capability).update();
        accounts.audit(admin.getName(), "CLEAR_GROUP_RULE", id);
    }

    @PutMapping("/api/users/{id}/quotas/{capability}")
    @Transactional
    public void quota(@PathVariable String id, @PathVariable String capability, @RequestBody Quota input, Principal admin) {
        requireAccount(id);
        Integer limit = input.dailyLimit();
        validate(capability, limit == null ? 0 : limit);
        if (limit == null) {
            db.sql("DELETE FROM user_quotas WHERE account_id=? AND capability=?").params(id, capability).update();
        } else {
            db.sql("""
                    INSERT INTO user_quotas(account_id,capability,daily_limit) VALUES (?,?,?)
                    ON CONFLICT(account_id,capability) DO UPDATE SET daily_limit=excluded.daily_limit
                    """).params(id, capability, limit).update();
        }
        accounts.audit(admin.getName(), "UPDATE_USER_QUOTA", id);
    }

    private static String groupName(String value) {
        if (value == null || value.isBlank() || value.strip().length() > 80) {
            throw Accounts.failure(HttpStatus.BAD_REQUEST, "INVALID_GROUP_NAME");
        }
        return value.strip();
    }

    private static void validate(String capability, int limit) {
        if (!Accounts.CAPABILITIES.contains(capability) || limit < 0 || limit > 1_000_000) {
            throw Accounts.failure(HttpStatus.BAD_REQUEST, "INVALID_QUOTA");
        }
    }

    private void requireAccount(String id) {
        if (db.sql("SELECT id FROM accounts WHERE id=?").param(id).query(String.class).optional().isEmpty()) {
            throw Accounts.failure(HttpStatus.NOT_FOUND, "ACCOUNT_NOT_FOUND");
        }
    }

    private void requireGroup(String id) {
        if (db.sql("SELECT id FROM user_groups WHERE id=?").param(id).query(String.class).optional().isEmpty()) {
            throw Accounts.failure(HttpStatus.NOT_FOUND, "GROUP_NOT_FOUND");
        }
    }

    @ExceptionHandler(ResponseStatusException.class)
    ProblemDetail handle(ResponseStatusException error) {
        ProblemDetail detail = ProblemDetail.forStatus(error.getStatusCode());
        detail.setProperty("code", error.getReason());
        return detail;
    }
}
