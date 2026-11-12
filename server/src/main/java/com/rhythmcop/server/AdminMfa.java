package com.rhythmcop.server;

import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Base64;
import javax.crypto.Cipher;
import javax.crypto.Mac;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpSession;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Service;

@Service
class AdminMfa {
    private static final SecureRandom RANDOM = new SecureRandom();
    private static final String BASE32 = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
    private final JdbcClient db;
    private final Accounts accounts;
    private final SecretKeySpec encryptionKey;
    private final byte[] bootstrapToken;

    AdminMfa(JdbcClient db, Accounts accounts, @Value("${rhythm.mfa-key}") String key,
             @Value("${RHYTHM_MFA_BOOTSTRAP_TOKEN:}") String bootstrapToken) throws Exception {
        if (key.length() < 12) {
            throw new IllegalArgumentException("MFA encryption key is too short");
        }
        this.db = db;
        this.accounts = accounts;
        if (!bootstrapToken.isBlank() && !bootstrapToken.matches("[A-Za-z0-9_-]{43}")) {
            throw new IllegalArgumentException("MFA bootstrap token must be a base64url-encoded 32-byte secret");
        }
        this.bootstrapToken = bootstrapToken.isBlank() ? null : bootstrapToken.getBytes(StandardCharsets.US_ASCII);
        this.encryptionKey = new SecretKeySpec(MessageDigest.getInstance("SHA-256")
                .digest(key.getBytes(StandardCharsets.UTF_8)), "AES");
    }

    boolean enrolled(String username) {
        return encryptedSecret(username) != null;
    }

    String enroll(String username, HttpSession session, String token) {
        if (enrolled(username)) {
            throw Accounts.failure(HttpStatus.CONFLICT, "MFA_ALREADY_ENROLLED");
        }
        accounts.limit("admin-mfa-bootstrap:" + username, 5);
        if (bootstrapToken == null || token == null || !token.matches("[A-Za-z0-9_-]{43}")
                || !MessageDigest.isEqual(bootstrapToken, token.getBytes(StandardCharsets.US_ASCII))) {
            throw Accounts.failure(HttpStatus.FORBIDDEN, "MFA_BOOTSTRAP_REQUIRED");
        }
        byte[] secret = new byte[20];
        RANDOM.nextBytes(secret);
        session.setAttribute("MFA_BOOTSTRAPPED_PENDING", encrypt(secret));
        session.setAttribute("MFA_PENDING_UNTIL", Accounts.now() + 600);
        return base32(secret);
    }

    void verify(String username, String code, HttpServletRequest request) {
        accounts.limit("admin-mfa:" + username, 8);
        HttpSession session = request.getSession();
        String secret = encryptedSecret(username);
        boolean enrolling = secret == null;
        if (enrolling) {
            secret = (String) session.getAttribute("MFA_BOOTSTRAPPED_PENDING");
            Long expires = (Long) session.getAttribute("MFA_PENDING_UNTIL");
            if (secret == null || expires == null || expires < Accounts.now()) {
                throw Accounts.failure(HttpStatus.CONFLICT, "MFA_ENROLLMENT_EXPIRED");
            }
        }
        long step = matchStep(decrypt(secret), code);
        int changed = enrolling
                ? db.sql("""
                        INSERT INTO administrator_mfa(username,encrypted_secret,last_step) VALUES (?,?,?)
                        ON CONFLICT (username) DO NOTHING
                        """).params(username, secret, step).update()
                : db.sql("UPDATE administrator_mfa SET last_step=? WHERE username=? AND last_step<?")
                        .params(step, username, step).update();
        if (changed != 1) {
            throw Accounts.failure(HttpStatus.UNAUTHORIZED, "MFA_CODE_REPLAYED");
        }
        request.changeSessionId();
        session.removeAttribute("MFA_BOOTSTRAPPED_PENDING");
        session.removeAttribute("MFA_PENDING_UNTIL");
        session.setAttribute("MFA_ADMIN", username);
        accounts.audit(username, enrolling ? "ENROLL_MFA" : "VERIFY_MFA", username);
    }

    private String encryptedSecret(String username) {
        return db.sql("SELECT encrypted_secret FROM administrator_mfa WHERE username=?")
                .param(username).query(String.class).optional().orElse(null);
    }

    private static long matchStep(byte[] secret, String code) {
        if (code == null || !code.matches("[0-9]{6}")) {
            throw Accounts.failure(HttpStatus.BAD_REQUEST, "INVALID_MFA_CODE");
        }
        long current = Accounts.now() / 30;
        for (long step = current - 1; step <= current + 1; step++) {
            try {
                Mac mac = Mac.getInstance("HmacSHA1");
                mac.init(new SecretKeySpec(secret, "HmacSHA1"));
                byte[] digest = mac.doFinal(ByteBuffer.allocate(8).putLong(step).array());
                int offset = digest[digest.length - 1] & 15;
                int value = (ByteBuffer.wrap(digest, offset, 4).getInt() & Integer.MAX_VALUE) % 1000000;
                String expected = String.format(java.util.Locale.ROOT, "%06d", value);
                if (MessageDigest.isEqual(expected.getBytes(StandardCharsets.US_ASCII),
                        code.getBytes(StandardCharsets.US_ASCII))) {
                    return step;
                }
            } catch (java.security.GeneralSecurityException error) {
                throw new IllegalStateException(error);
            }
        }
        throw Accounts.failure(HttpStatus.UNAUTHORIZED, "INVALID_MFA_CODE");
    }

    private String encrypt(byte[] secret) {
        byte[] nonce = new byte[12];
        RANDOM.nextBytes(nonce);
        byte[] encrypted = crypt(Cipher.ENCRYPT_MODE, nonce, secret);
        return Base64.getEncoder().encodeToString(ByteBuffer.allocate(nonce.length + encrypted.length)
                .put(nonce).put(encrypted).array());
    }

    private byte[] decrypt(String secret) {
        ByteBuffer value = ByteBuffer.wrap(Base64.getDecoder().decode(secret));
        byte[] nonce = new byte[12];
        value.get(nonce);
        byte[] encrypted = new byte[value.remaining()];
        value.get(encrypted);
        return crypt(Cipher.DECRYPT_MODE, nonce, encrypted);
    }

    private byte[] crypt(int mode, byte[] nonce, byte[] value) {
        try {
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(mode, encryptionKey, new GCMParameterSpec(128, nonce));
            return cipher.doFinal(value);
        } catch (java.security.GeneralSecurityException error) {
            throw new IllegalStateException("Cannot read administrator MFA secret", error);
        }
    }

    private static String base32(byte[] secret) {
        StringBuilder encoded = new StringBuilder();
        int buffer = 0;
        int bits = 0;
        for (byte value : secret) {
            buffer = (buffer << 8) | (value & 255);
            bits += 8;
            while (bits >= 5) {
                bits -= 5;
                encoded.append(BASE32.charAt((buffer >>> bits) & 31));
            }
        }
        return encoded.toString();
    }
}
