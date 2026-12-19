package com.beatpeck.server;

import java.io.IOException;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.HttpStatus;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.core.userdetails.User;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.security.provisioning.InMemoryUserDetailsManager;
import org.springframework.security.web.SecurityFilterChain;
import org.springframework.security.web.servlet.util.matcher.PathPatternRequestMatcher;
import org.springframework.security.authorization.AuthorizationDecision;
import org.springframework.web.cors.CorsConfiguration;
import org.springframework.web.cors.UrlBasedCorsConfigurationSource;
import org.springframework.web.filter.OncePerRequestFilter;
import org.springframework.web.server.ResponseStatusException;
import org.springframework.security.web.authentication.UsernamePasswordAuthenticationFilter;
import java.util.Arrays;
import java.util.List;
import java.util.concurrent.Semaphore;

@Configuration
class SecurityConfiguration {
    @Bean
    UrlBasedCorsConfigurationSource corsConfigurationSource(
            @Value("${RHYTHM_ADMIN_ORIGINS:}") String origins) {
        CorsConfiguration cors = new CorsConfiguration();
        cors.setAllowedOrigins(Arrays.stream(origins.split(",")).map(String::strip).filter(value -> !value.isBlank()).toList());
        cors.setAllowCredentials(true);
        cors.setAllowedMethods(List.of("GET", "POST", "PUT", "DELETE", "OPTIONS"));
        cors.setAllowedHeaders(List.of("Content-Type", "X-CSRF-TOKEN"));
        var source = new UrlBasedCorsConfigurationSource();
        source.registerCorsConfiguration("/admin/**", cors);
        source.registerCorsConfiguration("/login", cors);
        source.registerCorsConfiguration("/logout", cors);
        return source;
    }
    @Bean
    PasswordEncoder passwordEncoder() {
        return new BCryptPasswordEncoder(12);
    }

    @Bean
    InMemoryUserDetailsManager administrator(
            PasswordEncoder encoder,
            @Value("${RHYTHM_ADMIN_PASSWORD}") String password) {
        Accounts.validatePassword(password);
        return new InMemoryUserDetailsManager(User.withUsername("admin")
                .password(encoder.encode(password)).roles("ADMIN").build());
    }

    @Bean
    SecurityFilterChain security(HttpSecurity http, Accounts accounts,
                                 @Value("${rhythm.mfa.enabled:true}") boolean mfaEnabled) throws Exception {
        return http.cors(org.springframework.security.config.Customizer.withDefaults()).authorizeHttpRequests(requests -> requests
                        .requestMatchers("/admin/mfa/**").hasRole("ADMIN")
                        .requestMatchers("/admin/api/**").access((authentication, context) -> {
                            var session = context.getRequest().getSession(false);
                            return new AuthorizationDecision(session != null
                                    && authentication.get().getAuthorities().stream().anyMatch(
                                        role -> role.getAuthority().equals("ROLE_ADMIN"))
                                    && (!mfaEnabled || authentication.get().getName()
                                        .equals(session.getAttribute("MFA_ADMIN"))));
                        })
                        .requestMatchers("/admin/csrf",
                                "/v1/**", "/healthz", "/login", "/error").permitAll()
                        .anyRequest().denyAll())
                .csrf(csrf -> csrf.ignoringRequestMatchers(
                        PathPatternRequestMatcher.withDefaults().matcher("/v1/**")))
                .exceptionHandling(errors -> errors.defaultAuthenticationEntryPointFor(
                        new org.springframework.security.web.authentication.HttpStatusEntryPoint(
                                HttpStatus.UNAUTHORIZED),
                        request -> request.getServletPath().startsWith("/admin/mfa/")
                                || request.getServletPath().startsWith("/admin/api/")))
                .addFilterBefore(new OncePerRequestFilter() {
                    private final org.springframework.security.web.util.matcher.RequestMatcher loginRequest =
                            PathPatternRequestMatcher.withDefaults().matcher(org.springframework.http.HttpMethod.POST, "/login");
                    private final org.springframework.security.web.util.matcher.RequestMatcher releaseRequest =
                            PathPatternRequestMatcher.withDefaults().matcher("/v1/releases/**");
                    private final Semaphore releaseTransfers = new Semaphore(32);
                    @Override
                    protected void doFilterInternal(HttpServletRequest request, HttpServletResponse response,
                                                    FilterChain chain) throws ServletException, IOException {
                        if (loginRequest.matches(request)) {
                            try {
                                accounts.limit("admin-password-ip:" + request.getRemoteAddr(), 8);
                                accounts.limit("admin-password", 30);
                            } catch (ResponseStatusException error) {
                                response.setStatus(error.getStatusCode().value());
                                return;
                            }
                        }
                        if (!releaseRequest.matches(request)) {
                            chain.doFilter(request, response);
                            return;
                        }
                        // Hold the permit through Spring MVC's synchronous resource write.
                        if (!releaseTransfers.tryAcquire()) {
                            response.setStatus(HttpStatus.TOO_MANY_REQUESTS.value());
                            return;
                        }
                        try {
                            chain.doFilter(request, response);
                        } finally {
                            releaseTransfers.release();
                        }
                    }
                }, UsernamePasswordAuthenticationFilter.class)
                .formLogin(login -> login.loginPage("/admin/csrf").loginProcessingUrl("/login")
                        .successHandler((request, response, authentication) -> response.setStatus(204))
                        .failureHandler((request, response, error) -> response.setStatus(401)))
                .logout(logout -> logout.logoutSuccessHandler((request, response, authentication) -> response.setStatus(204)))
                .build();
    }
}
