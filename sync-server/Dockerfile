# Stage 1: Compile TypeScript with pnpm
FROM node:24-alpine AS builder
WORKDIR /app

RUN npm install -g pnpm@12

COPY package.json pnpm-lock.yaml tsconfig.json ./
RUN pnpm install --frozen-lockfile

COPY src ./src
RUN pnpm run build

# Stage 2: Minimal production runtime (zero runtime dependencies, non-root user)
FROM node:24-alpine AS runtime
WORKDIR /app

ENV NODE_ENV=production \
    HOST=0.0.0.0 \
    PORT=8787 \
    DATA_DIR=/data

RUN mkdir -p /data && chown -R node:node /data /app

COPY --chown=node:node package.json ./
COPY --from=builder --chown=node:node /app/dist ./dist

USER node

EXPOSE 8787

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:' + (process.env.PORT || 8787) + '/v1/health').then((r) => process.exit(r.ok ? 0 : 1)).catch(() => process.exit(1))"

CMD ["node", "dist/index.js"]
