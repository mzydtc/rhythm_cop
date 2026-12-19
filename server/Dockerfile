FROM eclipse-temurin:21-jre-jammy
RUN apt-get update && apt-get install -y --no-install-recommends curl \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /app
USER 10001:10001
EXPOSE 8080
ENTRYPOINT ["java", "-cp", "/app/release", "org.springframework.boot.loader.launch.JarLauncher"]
