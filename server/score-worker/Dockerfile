FROM node:22-bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends python3 util-linux libseccomp2 fontconfig fonts-dejavu-core \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /worker
COPY tools/score_import/package.json tools/score_import/package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts
COPY tools/score_import/guitar_pro.mjs tools/score_import/render_score.mjs server/score-worker/worker.py server/score-worker/parser_sandbox.py ./
COPY --chmod=0555 server/score-worker/bin/parse-score ./parse-score
USER node
EXPOSE 8081
ENTRYPOINT ["python3", "/worker/worker.py"]
