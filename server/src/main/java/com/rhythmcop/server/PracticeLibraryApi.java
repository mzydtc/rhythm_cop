package com.rhythmcop.server;

import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ProblemDetail;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.databind.ObjectMapper;
import tools.jackson.databind.JsonNode;

@RestController
@RequestMapping("/v1/library")
class PracticeLibraryApi {
    private static final int MAX_BYTES = 2 * 1024 * 1024;
    private static final String STANDALONE = "standalone-practice";
    private final Accounts accounts;
    private final JdbcClient db;
    private final ObjectMapper json;

    PracticeLibraryApi(Accounts accounts, JdbcClient db, ObjectMapper json) {
        this.accounts = accounts;
        this.db = db;
        this.json = json;
    }

    record Project(String id, String name, int currentBpm, int targetBpm,
                   boolean archived, boolean deleted, boolean pinned) {}
    record Item(String id, String projectId, String name, boolean archived, boolean deleted, boolean pinned) {}
    record Library(long revision, List<Project> projects, List<Item> items, Map<String, JsonNode> documents) {}

    @GetMapping
    Library read(@RequestHeader(name = "Authorization", required = false) String authorization) {
        String account = account(authorization);
        return db.sql("SELECT tree_json FROM practice_library WHERE account_id=?")
                .param(account).query(String.class).optional()
                .map(tree -> json.readValue(tree, Library.class))
                .orElseGet(() -> new Library(0, List.of(), List.of(), Map.of()));
    }

    @PutMapping(consumes = MediaType.APPLICATION_JSON_VALUE)
    Library update(@RequestHeader(name = "Authorization", required = false) String authorization,
                   HttpServletRequest request) throws IOException {
        String account = account(authorization);
        if (request.getContentLengthLong() > MAX_BYTES) throw tooLarge();
        byte[] bytes = request.getInputStream().readNBytes(MAX_BYTES + 1);
        if (bytes.length > MAX_BYTES) throw tooLarge();
        Library input;
        try {
            input = json.readValue(bytes, Library.class);
        } catch (tools.jackson.core.JacksonException error) {
            throw invalid();
        }
        validate(input);
        Library updated = new Library(input.revision() + 1, input.projects(), input.items(),
                input.documents() == null ? Map.of() : input.documents());
        String tree = json.writeValueAsString(updated);
        int changed = input.revision() == 0
                ? db.sql("""
                    INSERT INTO practice_library(account_id,revision,tree_json) VALUES (?,?,?)
                    ON CONFLICT(account_id) DO NOTHING
                    """).params(account, updated.revision(), tree).update()
                : db.sql("""
                    UPDATE practice_library SET revision=?,tree_json=? WHERE account_id=? AND revision=?
                    """).params(updated.revision(), tree, account, input.revision()).update();
        if (changed == 0) throw Accounts.failure(HttpStatus.CONFLICT, "LIBRARY_CHANGED");
        return updated;
    }

    private String account(String authorization) {
        return accounts.session(AccountApi.bearer(authorization)).accountId();
    }

    private static void validate(Library input) {
        if (input == null || input.revision() < 0 || input.revision() == Long.MAX_VALUE
                || input.projects() == null || input.projects().size() > 500
                || input.items() == null || input.items().size() > 5000) throw invalid();
        var projectIds = new HashSet<String>();
        projectIds.add(STANDALONE);
        for (Project project : input.projects()) {
            if (project == null || !validId(project.id(), "project-")
                    || !projectIds.add(project.id()) || !validName(project.name())
                    || project.currentBpm() < 1 || project.targetBpm() < 1) throw invalid();
        }
        var itemIds = new HashSet<String>();
        for (Item item : input.items()) {
            if (item == null || !validId(item.id(), "item-") || !itemIds.add(item.id())
                    || !projectIds.contains(item.projectId()) || !validName(item.name())) throw invalid();
        }
        if (input.documents() != null) {
            if (input.documents().size() > 10000) throw invalid();
            for (var entry : input.documents().entrySet()) {
                String[] key = entry.getKey().split("/", -1);
                if (key.length != 2 || !key[1].matches("[a-zA-Z0-9_-]{1,120}\\.json")
                        || !(key[0].equals("generated") || projectIds.contains(key[0])
                             || itemIds.contains(key[0]))
                        || entry.getValue() == null || !entry.getValue().isObject()) throw invalid();
            }
        }
    }

    private static boolean validId(String id, String prefix) {
        return id != null && id.matches(prefix + "[a-f0-9]{32}");
    }

    private static boolean validName(String name) {
        return name != null && !name.isBlank() && name.length() <= 160;
    }

    private static ResponseStatusException invalid() {
        return Accounts.failure(HttpStatus.BAD_REQUEST, "INVALID_LIBRARY");
    }

    private static ResponseStatusException tooLarge() {
        return Accounts.failure(HttpStatus.PAYLOAD_TOO_LARGE, "LIBRARY_TOO_LARGE");
    }

    @ExceptionHandler(ResponseStatusException.class)
    ProblemDetail handle(ResponseStatusException error) {
        ProblemDetail detail = ProblemDetail.forStatus(error.getStatusCode());
        detail.setProperty("code", error.getReason());
        return detail;
    }
}
