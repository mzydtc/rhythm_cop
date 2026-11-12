package com.rhythmcop.server;

import jakarta.servlet.http.HttpServletRequest;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.net.SocketTimeoutException;
import java.time.Duration;
import org.apache.coyote.http11.AbstractHttp11Protocol;
import org.springframework.boot.tomcat.servlet.TomcatServletWebServerFactory;
import org.springframework.boot.web.server.WebServerFactoryCustomizer;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.HttpStatus;

@Configuration
class BoundedUpload {
    @Bean
    WebServerFactoryCustomizer<TomcatServletWebServerFactory> uploadIdleTimeout() {
        return factory -> factory.addConnectorCustomizers(connector -> {
            if (connector.getProtocolHandler() instanceof AbstractHttp11Protocol<?> protocol) {
                protocol.setDisableUploadTimeout(false);
                protocol.setConnectionUploadTimeout(5000);
            }
        });
    }

    static byte[] read(HttpServletRequest request, int limit, Duration duration, String sizeError) throws IOException {
        if (request.getContentLengthLong() > limit) {
            throw Accounts.failure(HttpStatus.PAYLOAD_TOO_LARGE, sizeError);
        }
        long deadline = System.nanoTime() + duration.toNanos();
        var body = new ByteArrayOutputStream();
        byte[] chunk = new byte[16384];
        try {
            var input = request.getInputStream();
            for (;;) {
                int count = input.read(chunk, 0, Math.min(chunk.length, limit - body.size() + 1));
                if (System.nanoTime() - deadline >= 0) throw timeout();
                if (count < 0) return body.toByteArray();
                if (count > limit - body.size()) throw Accounts.failure(HttpStatus.PAYLOAD_TOO_LARGE, sizeError);
                body.write(chunk, 0, count);
            }
        } catch (SocketTimeoutException error) {
            throw timeout();
        }
    }

    private static org.springframework.web.server.ResponseStatusException timeout() {
        return Accounts.failure(HttpStatus.REQUEST_TIMEOUT, "UPLOAD_TIMEOUT");
    }
}
