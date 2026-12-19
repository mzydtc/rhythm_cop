package com.beatpeck.server;

import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.io.OutputStream;
import java.io.RandomAccessFile;
import java.net.SocketTimeoutException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.security.DigestInputStream;
import java.security.DigestOutputStream;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.Principal;
import java.time.Duration;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import java.util.concurrent.Semaphore;
import java.util.zip.ZipException;
import java.util.zip.ZipFile;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.core.io.FileSystemResource;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.http.*;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.transaction.support.TransactionTemplate;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;

@RestController
class PackageReleaseApi {
    private static final long MAX_SIZE = 512L * 1024 * 1024;
    private static final long DISK_RESERVE = 512L * 1024 * 1024;
    private static final Duration UPLOAD_TIMEOUT = Duration.ofMinutes(15);
    private static final Map<String, String> FILENAME_PATTERNS = Map.of(
            "windows-x64", "BeatPeck-Windows-x64-%s.zip",
            "windows-arm64", "BeatPeck-Windows-arm64-%s.zip",
            "macos-universal", "BeatPeck-macOS-Universal-%s.dmg");
    private final JdbcClient db;
    private final Accounts accounts;
    private final TransactionTemplate transactions;
    private final Path directory;
    private final Semaphore uploads = new Semaphore(1);

    PackageReleaseApi(JdbcClient db, Accounts accounts, TransactionTemplate transactions,
                      @Value("${RHYTHM_RELEASE_DIRECTORY:release-packages}") String directory) {
        this.db = db;
        this.accounts = accounts;
        this.transactions = transactions;
        this.directory = Path.of(directory).toAbsolutePath();
    }

    record Release(String platform, String version, String filename, long size, String sha256,
                   String notes, long publishedAt, boolean published, String downloadPath) {}
    record Stored(Release release, String fileId) {}

    private static final String SELECT = """
            SELECT platform, version, size_bytes, sha256, notes, published_at, published, file_id
            FROM package_release
            """;

    private List<Stored> releases(String clause, Object... parameters) {
        return db.sql(SELECT + clause).params(parameters).query((row, index) -> {
            String platform = row.getString("platform");
            String version = row.getString("version");
            return new Stored(new Release(platform, version, FILENAME_PATTERNS.get(platform).formatted(version),
                    row.getLong("size_bytes"), row.getString("sha256"), row.getString("notes"),
                    row.getLong("published_at"), row.getBoolean("published"),
                    "/v1/releases/" + platform + "/" + version + "/download"), row.getString("file_id"));
        }).list();
    }

    @GetMapping("/admin/api/releases")
    List<Release> list() {
        return releases(" ORDER BY CASE WHEN published_at=0 THEN 0 ELSE 1 END, published_at DESC, platform, version DESC").stream().map(Stored::release).toList();
    }

    // The explicit draft path fails closed if the management UI reaches an older API.
    @PostMapping(path = {"/admin/api/releases/{platform}/{version}/draft", "/admin/api/releases/{platform}/{version}"},
            consumes = MediaType.APPLICATION_OCTET_STREAM_VALUE)
    @ResponseStatus(HttpStatus.CREATED)
    Release upload(@PathVariable String platform, @PathVariable String version,
                   @RequestParam(defaultValue = "") String notes, Principal principal,
                   HttpServletRequest request) throws IOException, NoSuchAlgorithmException {
        validate(platform, version);
        if (notes.length() > 500) throw Accounts.failure(HttpStatus.BAD_REQUEST, "INVALID_RELEASE_NOTES");
        if (request.getContentLengthLong() > MAX_SIZE) throw tooLarge();
        if (!uploads.tryAcquire()) throw Accounts.failure(HttpStatus.TOO_MANY_REQUESTS, "RELEASE_UPLOAD_BUSY");
        Path file = null;
        boolean saved = false;
        try {
            if (!releases(" WHERE platform=? AND version=?", platform, version).isEmpty()) {
                throw Accounts.failure(HttpStatus.CONFLICT, "RELEASE_EXISTS");
            }
            Files.createDirectories(directory);
            long length = request.getContentLengthLong();
            long required = length < 0 ? MAX_SIZE : length;
            if (Files.getFileStore(directory).getUsableSpace() < required + DISK_RESERVE) {
                throw Accounts.failure(HttpStatus.INSUFFICIENT_STORAGE, "RELEASE_STORAGE_LOW");
            }
            String fileId = Accounts.id();
            file = Files.createFile(directory.resolve(fileId));
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            long size = 0;
            long deadline = System.nanoTime() + UPLOAD_TIMEOUT.toNanos();
            try (var output = new DigestOutputStream(Files.newOutputStream(file), digest)) {
                byte[] buffer = new byte[65536];
                var input = request.getInputStream();
                for (int count; (count = input.read(buffer)) != -1;) {
                    if (System.nanoTime() - deadline >= 0) throw new SocketTimeoutException();
                    size += count;
                    if (size > MAX_SIZE) throw tooLarge();
                    output.write(buffer, 0, count);
                }
            } catch (SocketTimeoutException error) {
                throw Accounts.failure(HttpStatus.REQUEST_TIMEOUT, "UPLOAD_TIMEOUT");
            }
            if (size == 0) throw Accounts.failure(HttpStatus.BAD_REQUEST, "EMPTY_RELEASE");
            if (length >= 0 && length != size) throw invalidPackage();
            validatePackage(file, platform, version, size);
            String hash = HexFormat.of().formatHex(digest.digest());
            // Zero distinguishes a never-published draft from a withdrawn release.
            long fileSize = size;
            try {
                transactions.executeWithoutResult(status -> {
                    db.sql("""
                            INSERT INTO package_release(platform,version,size_bytes,sha256,notes,published_at,published,file_id)
                            VALUES (?,?,?,?,?,?,?,?)
                            """).params(platform, version, fileSize, hash, notes, 0L, false, fileId).update();
                    accounts.audit(principal.getName(), "UPLOAD_RELEASE_DRAFT", platform + ":" + version);
                });
            } catch (DuplicateKeyException error) {
                throw Accounts.failure(HttpStatus.CONFLICT, "RELEASE_EXISTS");
            }
            saved = true;
            return new Release(platform, version, FILENAME_PATTERNS.get(platform).formatted(version), size, hash, notes, 0L, false,
                    "/v1/releases/" + platform + "/" + version + "/download");
        } finally {
            try {
                if (!saved && file != null) Files.deleteIfExists(file);
            } finally {
                uploads.release();
            }
        }
    }

    private static void validatePackage(Path file, String platform, String version, long size) throws IOException {
        // Inspect the container only. Never extract or run uploaded content.
        if (platform.equals("macos-universal")) {
            if (size <= 512) throw invalidPackage();
            try (var image = new RandomAccessFile(file.toFile(), "r")) {
                image.seek(size - 512);
                if (image.readInt() != 0x6b6f6c79 || image.readInt() != 4 || image.readInt() != 512) {
                    throw invalidPackage(); // UDIF "koly" trailer, version and header size
                }
            }
            return;
        }
        try (var zip = new ZipFile(file.toFile())) {
            // A wrong label would permanently occupy the version and fail client verification.
            String comment = zip.getComment();
            if (comment != null && comment.startsWith("BeatPeck/1 ")) {
                String identity = "BeatPeck/1 " + platform + " " + version + " ";
                if (!comment.startsWith(identity) || comment.length() != identity.length() + 512
                        || zip.getEntry("BeatPeck/Updater.exe") == null
                        || zip.getEntry("BeatPeck/beatpeck.files") == null) {
                    throw Accounts.failure(HttpStatus.BAD_REQUEST, "RELEASE_MISMATCH");
                }
            }
            boolean hasContent = false;
            var entries = zip.entries();
            while (entries.hasMoreElements()) {
                var entry = entries.nextElement();
                String name = entry.getName().replace('\\', '/');
                if (name.startsWith("/") || name.contains(":") || ("/" + name + "/").contains("/../")) {
                    throw invalidPackage();
                }
                if (!entry.isDirectory() && entry.getSize() > 0) hasContent = true;
            }
            if (!hasContent) throw invalidPackage();
        } catch (ZipException | IllegalArgumentException error) {
            throw invalidPackage();
        }
    }

    record Publication(Boolean published) {}

    @PutMapping("/admin/api/releases/{platform}/{version}")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void publication(@PathVariable String platform, @PathVariable String version,
                     @RequestBody Publication body, Principal principal) throws IOException, NoSuchAlgorithmException {
        validate(platform, version);
        if (body.published() == null) throw Accounts.failure(HttpStatus.BAD_REQUEST, "INVALID_RELEASE");
        var stored = find(platform, version, false);
        if (stored.release().published() == body.published()) return;
        if (body.published()) {
            Path file = checkedFile(stored);
            validatePackage(file, platform, version, stored.release().size());
            var digest = MessageDigest.getInstance("SHA-256");
            try (var input = new DigestInputStream(Files.newInputStream(file), digest)) {
                input.transferTo(OutputStream.nullOutputStream());
            }
            if (!HexFormat.of().formatHex(digest.digest()).equals(stored.release().sha256())) {
                throw invalidPackage();
            }
        }
        transactions.executeWithoutResult(status -> {
            long previous = stored.release().publishedAt();
            if (db.sql("UPDATE package_release SET published=?,published_at=? " +
                    "WHERE platform=? AND version=? AND published=? AND published_at=?")
                    .params(body.published(), body.published() ? Accounts.now() : previous,
                            platform, version, stored.release().published(), previous).update() != 1) {
                throw Accounts.failure(HttpStatus.CONFLICT, "STATE_CONFLICT");
            }
            String action = previous == 0 ? "PUBLISH_RELEASE" : "REPUBLISH_RELEASE";
            accounts.audit(principal.getName(), body.published() ? action : "WITHDRAW_RELEASE",
                    platform + ":" + version);
        });
    }

    @GetMapping("/v1/releases/{platform}/latest")
    ResponseEntity<Release> latest(@PathVariable String platform) {
        validate(platform, null);
        var stored = releases(" WHERE platform=? AND published=?", platform, true).stream()
                .max((a, b) -> compareVersions(a.release().version(), b.release().version()))
                .orElseThrow(PackageReleaseApi::missing);
        checkedFile(stored);
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(stored.release());
    }

    @GetMapping("/v1/releases/{platform}/{version}/download")
    ResponseEntity<FileSystemResource> download(@PathVariable String platform, @PathVariable String version,
                                                 HttpServletRequest request) {
        validate(platform, version);
        var stored = find(platform, version, true);
        var release = stored.release();
        var file = new FileSystemResource(checkedFile(stored));
        var ranges = request.getHeaders(HttpHeaders.RANGE);
        if (ranges.hasMoreElements() && (ranges.nextElement().contains(",") || ranges.hasMoreElements())) {
            return ResponseEntity.status(416).header(HttpHeaders.CONTENT_RANGE, "bytes */" + release.size()).build();
        }
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .contentType(MediaType.APPLICATION_OCTET_STREAM)
                .header(HttpHeaders.CONTENT_DISPOSITION, ContentDisposition.attachment().filename(release.filename()).build().toString())
                .eTag("\"" + release.sha256() + "\"").body(file);
    }

    private Stored find(String platform, String version, boolean publishedOnly) {
        return releases(" WHERE platform=? AND version=?", platform, version).stream()
                .filter(stored -> !publishedOnly || stored.release().published())
                .findFirst().orElseThrow(PackageReleaseApi::missing);
    }

    private Path checkedFile(Stored stored) {
        if (!stored.fileId().matches("[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}")) throw missing();
        Path file = directory.resolve(stored.fileId());
        try {
            if (!Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS) || !Files.isReadable(file)
                    || Files.size(file) != stored.release().size()) throw missing();
            return file;
        } catch (IOException error) {
            throw missing();
        }
    }

    private static void validate(String platform, String version) {
        if (!FILENAME_PATTERNS.containsKey(platform) || (version != null &&
                !version.matches("(0|[1-9][0-9]{0,8})\\.(0|[1-9][0-9]{0,8})\\.(0|[1-9][0-9]{0,8})"))) {
            throw Accounts.failure(HttpStatus.BAD_REQUEST, "INVALID_RELEASE");
        }
    }

    private static int compareVersions(String left, String right) {
        String[] a = left.split("\\.");
        String[] b = right.split("\\.");
        for (int i = 0; i < a.length; i++) {
            int comparison = Integer.compare(Integer.parseInt(a[i]), Integer.parseInt(b[i]));
            if (comparison != 0) return comparison;
        }
        return 0;
    }

    @ExceptionHandler(ResponseStatusException.class)
    ProblemDetail handle(ResponseStatusException error) {
        ProblemDetail detail = ProblemDetail.forStatus(error.getStatusCode());
        detail.setProperty("code", error.getReason());
        return detail;
    }

    private static ResponseStatusException invalidPackage() {
        return Accounts.failure(HttpStatus.BAD_REQUEST, "INVALID_PACKAGE");
    }

    private static ResponseStatusException missing() {
        return Accounts.failure(HttpStatus.NOT_FOUND, "RELEASE_NOT_FOUND");
    }

    private static ResponseStatusException tooLarge() {
        return Accounts.failure(HttpStatus.PAYLOAD_TOO_LARGE, "RELEASE_TOO_LARGE");
    }
}
