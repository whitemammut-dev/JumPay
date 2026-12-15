FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    JUMPAY_DATA_DIR=/data/jumpay \
    JUMPAY_SECRETS_DIR=/data/secrets \
    JUMPAY_ALLOW_EXTERNAL=1 \
    JUMPAY_BIND_HOST=0.0.0.0 \
    JUMPAY_BIND_PORT=8767

WORKDIR /app

RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    libffi-dev \
    && rm -rf /var/lib/apt/lists/*

COPY . /app

RUN pip install --no-cache-dir fastapi "uvicorn[standard]" httpx cryptography pynacl

RUN mkdir -p /data/jumpay /data/secrets

EXPOSE 8767

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8767/healthz')" || exit 1

CMD ["python", "-m", "jumpay.server"]
