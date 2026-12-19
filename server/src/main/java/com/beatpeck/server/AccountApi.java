package com.beatpeck.server;

import java.util.Map;
import jakarta.servlet.http.HttpServletRequest;
import org.springframework.http.HttpStatus;
import org.springframework.http.ProblemDetail;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;

@RestController
class AccountApi {
    private final Accounts accounts;

    AccountApi(Accounts accounts) {
        this.accounts = accounts;
    }

    record Register(String channel, String contact, String password) {}
    record Login(String channel, String identifier, String password) {}
    record Refresh(String refreshToken) {}

    @GetMapping("/healthz")
    Map<String, String> health() {
        return Map.of("status", "UP");
    }

    @PostMapping("/v1/registrations")
    @ResponseStatus(HttpStatus.ACCEPTED)
    Map<String, String> register(@RequestBody Register input, HttpServletRequest request) {
        accounts.limit("register:" + request.getRemoteAddr(), 10);
        return accounts.register(input.channel(), input.contact(), input.password());
    }

    @PostMapping("/v1/sessions")
    Accounts.Tokens login(@RequestBody Login input, HttpServletRequest request) {
        accounts.limit("login:" + request.getRemoteAddr(), 20);
        return accounts.login(input.channel(), input.identifier(), input.password());
    }

    @PostMapping("/v1/sessions/refresh")
    Accounts.Tokens refresh(@RequestBody Refresh input) {
        return accounts.refresh(input.refreshToken());
    }

    @GetMapping("/v1/session")
    Accounts.Workspace session(@RequestHeader(name = "Authorization", required = false) String authorization) {
        return accounts.workspace(accounts.session(bearer(authorization)).accountId());
    }

    @DeleteMapping("/v1/session")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void logout(@RequestHeader(name = "Authorization", required = false) String authorization) {
        accounts.logout(bearer(authorization));
    }

    @ExceptionHandler(ResponseStatusException.class)
    ProblemDetail handle(ResponseStatusException error) {
        ProblemDetail detail = ProblemDetail.forStatus(error.getStatusCode());
        detail.setProperty("code", error.getReason());
        return detail;
    }

    static String bearer(String header) {
        if (header == null || !header.startsWith("Bearer ")) {
            throw Accounts.failure(HttpStatus.UNAUTHORIZED, "MISSING_TOKEN");
        }
        return header.substring(7);
    }
}
