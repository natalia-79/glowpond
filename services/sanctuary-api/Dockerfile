FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    GLOWPOND_HOST=0.0.0.0 \
    GLOWPOND_PORT=8090 \
    GLOWPOND_DB_PATH=/data/glowpond.db \
    GLOWPOND_SQL_DIR=/app/db \
    GLOWPOND_SEED=true

RUN groupadd --gid 10001 glowpond \
    && useradd --uid 10001 --gid 10001 --create-home --shell /usr/sbin/nologin glowpond \
    && mkdir -p /app /data \
    && chown -R glowpond:glowpond /app /data

WORKDIR /app

COPY db /app/db
COPY services/sanctuary-api/sanctuary_api /app/sanctuary_api

USER 10001:10001

EXPOSE 8090

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
    CMD python3 -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8090/healthz', timeout=2).read()"

CMD ["python3", "-m", "sanctuary_api"]
