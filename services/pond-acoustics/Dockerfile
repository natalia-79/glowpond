FROM rust:1.85-alpine AS build

RUN apk add --no-cache musl-dev

WORKDIR /src
COPY services/pond-acoustics/Cargo.toml ./
COPY services/pond-acoustics/src ./src
# Pure std crate; create a placeholder so cargo treats this as a binary project root.
RUN mkdir -p src && cargo build --release \
    && cp target/release/pond-acoustics /usr/local/bin/pond-acoustics-bin

FROM alpine:3.20

RUN addgroup -g 10001 -S glowpond \
    && adduser -u 10001 -S -G glowpond -H -s /sbin/nologin glowpond \
    && mkdir -p /data \
    && chown 10001:10001 /data

COPY --from=build /usr/local/bin/pond-acoustics-bin /usr/local/bin/pond-acoustics

USER 10001:10001

ENV PORT=8092 \
    CORS_ORIGIN=* \
    ACOUSTICS_JOURNAL=/data/acoustics-sessions.jsonl

EXPOSE 8092

VOLUME ["/data"]

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
    CMD wget -qO- http://127.0.0.1:8092/healthz || exit 1

CMD ["pond-acoustics", "--serve", "--port", "8092"]
