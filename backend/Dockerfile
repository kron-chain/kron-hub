FROM node:26-slim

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

CMD ["node", "src/index.ts"]
