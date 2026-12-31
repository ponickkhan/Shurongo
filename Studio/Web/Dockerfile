FROM node:22-bookworm-slim AS js
FROM php:8.4-cli-bookworm
COPY --from=js /usr/local/bin/node /usr/local/bin/node
WORKDIR /work
USER 65534:65534
