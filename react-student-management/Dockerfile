# syntax=docker/dockerfile:1
FROM node:20-alpine AS build
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund && npm cache clean --force
COPY public ./public
COPY src ./src
RUN GENERATE_SOURCEMAP=false npm run build

FROM nginx:stable-alpine-slim
RUN apk add --no-cache jq
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /app/build/ /usr/share/nginx/html/
COPY --chmod=755 <<'EOF' /docker-entrypoint.d/40-runtime-config.sh
#!/bin/sh
set -eu

config=$(jq -cn --arg apiUrl "${REACT_APP_API_URL-http://localhost:8080}" '{apiUrl: $apiUrl}')
printf 'window.__STUDENT_APP_CONFIG__ = %s;\n' "$config" > /usr/share/nginx/html/runtime-config.js
EOF

EXPOSE 3000
