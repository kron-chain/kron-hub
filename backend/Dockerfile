FROM node:26-slim

LABEL org.opencontainers.image.source="https://github.com/kron-chain/kron-hub" \
      org.opencontainers.image.description="KRON <-> BSC USDT Bridge Relayer and Read-Only Status API" \
      org.opencontainers.image.licenses="GPL-3.0-or-later"

WORKDIR /app

RUN npm install --global pnpm@9.15.7

COPY package.json pnpm-lock.yaml ./
RUN pnpm install --prod --frozen-lockfile

COPY tsconfig.json ./
COPY src ./src

RUN mkdir -p /app/data && chown -R node:node /app/data

USER node

ENV NODE_ENV=production
ENV HOST=0.0.0.0
ENV PORT=8787
ENV SQLITE_PATH=/app/data/bridge.db

EXPOSE 8787

HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
  CMD ["node", "-e", "fetch('http://127.0.0.1:' + (process.env.PORT || 8787) + '/healthz').then((r) => process.exit(r.ok ? 0 : 1)).catch(() => process.exit(1))"]

CMD ["node", "src/index.ts"]
