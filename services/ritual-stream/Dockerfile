FROM golang:1.22-alpine AS build

WORKDIR /src
COPY services/ritual-stream/go.mod ./
COPY services/ritual-stream/ ./
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/ritual-stream ./cmd/ritual-stream

FROM alpine:3.20

RUN addgroup -g 10001 -S glowpond \
    && adduser -u 10001 -S -G glowpond -H -s /sbin/nologin glowpond

COPY --from=build /out/ritual-stream /usr/local/bin/ritual-stream

USER 10001:10001

ENV PORT=8091 \
    TICK_INTERVAL_MS=1000

EXPOSE 8091

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
    CMD wget -qO- http://127.0.0.1:8091/healthz || exit 1

CMD ["ritual-stream"]
