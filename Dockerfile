# Production Dockerfile for Microsoft CodePush Server on AKS
# Uses Azure Blob Storage (not Azurite) — set AZURE_STORAGE_* env vars at runtime.

FROM node:18-alpine AS builder

WORKDIR /app

RUN apk add --no-cache git

# Pin to a known-good commit; update as needed.
ARG CODEPUSH_SERVER_REF=main
RUN git clone --depth 1 --branch "${CODEPUSH_SERVER_REF}" \
    https://github.com/microsoft/code-push-server.git /src

WORKDIR /src/api

RUN npm ci && npm run build

# --- Production image ---
FROM node:18-alpine

ENV NODE_ENV=production
WORKDIR /app

RUN apk add --no-cache tini

COPY --from=builder /src/api/package.json /src/api/package-lock.json ./
RUN npm ci --omit=dev && npm cache clean --force

COPY --from=builder /src/api/bin ./bin

EXPOSE 3000

USER node

ENTRYPOINT ["/sbin/tini", "--"]
CMD ["node", "./bin/script/server.js"]
