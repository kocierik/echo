FROM python:3.11-slim

WORKDIR /app

# Install system dependencies
RUN apt-get update && \
    apt-get install -y --no-install-recommends gcc libpq-dev gosu libopus0 && \
    rm -rf /var/lib/apt/lists/*

# Install Python dependencies (with the dev extras, so `make test-all` and `make lint`
# run inside the api container)
COPY pyproject.toml .
RUN pip install --no-cache-dir ".[dev]"

# Voice fingerprint model (3D-Speaker CAM++, VoxCeleb; ~29 MB), checked against its hash
ARG VOICE_MODEL_URL=https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/3dspeaker_speech_campplus_sv_en_voxceleb_16k.onnx
ARG VOICE_MODEL_SHA256=98daf9bcf1c8abf3db374fec4c27a5eda7c58705bb3f180d057b085a72a88bb5
RUN mkdir -p /opt/models && \
    python -c "import hashlib, sys, urllib.request; \
data = urllib.request.urlopen(sys.argv[1], timeout=120).read(); \
assert hashlib.sha256(data).hexdigest() == sys.argv[2], 'voice model hash mismatch'; \
open('/opt/models/voice_embedding.onnx', 'wb').write(data)" "$VOICE_MODEL_URL" "$VOICE_MODEL_SHA256"

# Speech check before transcription (Silero VAD; ~0.6 MB), checked against its hash
ARG VAD_MODEL_URL=https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.onnx
ARG VAD_MODEL_SHA256=9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6
RUN python -c "import hashlib, sys, urllib.request; \
data = urllib.request.urlopen(sys.argv[1], timeout=120).read(); \
assert hashlib.sha256(data).hexdigest() == sys.argv[2], 'VAD model hash mismatch'; \
open('/opt/models/silero_vad.onnx', 'wb').write(data)" "$VAD_MODEL_URL" "$VAD_MODEL_SHA256"

# Copy application code
COPY . .

# Create non-root user and audio directory
RUN groupadd -r echo && \
    useradd -r -g echo -d /app -s /sbin/nologin echo && \
    chown -R echo:echo /app && \
    mkdir -p /data/audio && chown -R echo:echo /data/audio

# Entrypoint fixes volume permissions then drops to non-root
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

EXPOSE 8000

ENTRYPOINT ["/entrypoint.sh"]
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
