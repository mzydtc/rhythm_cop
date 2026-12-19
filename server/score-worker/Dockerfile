ARG NODE_IMAGE=node:22-bookworm-slim
FROM ${NODE_IMAGE}
RUN apt-get update && apt-get install -y --no-install-recommends python3 util-linux libseccomp2 \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /worker
COPY tools/score_import/package.json tools/score_import/package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts --no-audit --no-fund
COPY tools/score_import/guitar_pro.mjs tools/score_import/render_score.mjs server/score-worker/worker.py server/score-worker/parser_sandbox.py ./
COPY server/score-worker/bin/parse-score ./parse-score
RUN chmod 0555 ./parse-score
USER node
EXPOSE 8081
ENTRYPOINT ["python3", "/worker/worker.py"]
