# syntax=docker/dockerfile:1
# A self-hosted prompt-injection classifier for the gateway's guardrail. Serves
# Hugging Face Text Embeddings Inference's (TEI) text-classification API
# (`/predict {"inputs":[["…"]]}` → `[[{label,score}]…]`). The model is baked
# into the image at build time, so it runs with no network at all.
#
# Default model: ProtectAI deberta-v3-base-prompt-injection-v2 (Apache-2.0,
# non-gated → no HF token at build). Labels: INJECTION / SAFE. Override MODEL_ID /
# MODEL_REVISION to bake a different classifier (e.g. a multilingual one) — the
# guardrail's positive-label name is configurable on the consuming side.
# TEI cpu-1.9.4, pinned by digest.
FROM ghcr.io/huggingface/text-embeddings-inference:cpu-1.9.4@sha256:2538ea1c9640d3763b15af668039d24172d063b42337b0c27796fc2be180c78d

# The base's Debian packages fall behind its security fixes between TEI releases
# (openssl, brotli, perl…): take them at build, so the audit gate passes on what
# Debian has fixed. The release records the result by digest.
RUN set -eu; \
    apt-get update; \
    DEBIAN_FRONTEND=noninteractive apt-get -y upgrade --no-install-recommends; \
    apt-get clean; rm -rf /var/lib/apt/lists/*

# Pinned for reproducible, tamper-evident builds — bump deliberately.
ARG MODEL_ID=protectai/deberta-v3-base-prompt-injection-v2
ARG MODEL_REVISION=90c9989b1a342275dd0d1a95aad283c04e075671
ENV CLASSIFIER_MODEL_ID=${MODEL_ID} \
    CLASSIFIER_MODEL_REVISION=${MODEL_REVISION} \
    HUGGINGFACE_HUB_CACHE=/data

# Pre-download the model with TEI's own loader (guarantees the exact on-disk
# layout TEI reads back), then flatten the warmed HF-cache snapshot into a plain
# local directory at /models/classifier. The runtime CMD points `--model-id` at
# that local path, NOT the HF repo id — so TEI loads purely from disk and never
# resolves the repo/revision over the network.
#
# The warm-up cache under /data is emptied in the SAME layer once the flatten is
# verified: `cp -rL` dereferences the snapshot's symlinks into real files, so
# leaving /data behind ships the weights TWICE. The base image declares no
# VOLUME on /data, so the cache is genuinely committed — this is ~640 MB on a
# ~1.5 GB image. Delete only AFTER
# the config.json check, so a failed flatten never destroys the only copy.
#
# Why a local path and not the HF cache + HF_HUB_OFFLINE: TEI is the Rust
# `text-embeddings-router`; it ignores the Python `HF_HUB_OFFLINE` /
# `TRANSFORMERS_OFFLINE` vars and, given a repo id, still issues a hub request to
# resolve the revision. Where a network interface exists but egress is blocked
# (a Kubernetes NetworkPolicy, a restricted host) that request HANGS to its
# timeout (~30s) before falling back to cache, slow-starting the container into
# the liveness probe. A local directory path takes the hub out of the loop
# entirely — fast, offline load on every network shape (`--network none` and an
# egress-blocked-but-attached interface alike).
RUN set -eu; \
    text-embeddings-router --model-id "$CLASSIFIER_MODEL_ID" --revision "$CLASSIFIER_MODEL_REVISION" --port 8000 & \
    pid=$!; \
    ok=0; \
    for _ in $(seq 1 150); do \
        if curl -sf http://127.0.0.1:8000/health >/dev/null 2>&1; then ok=1; break; fi; \
        sleep 2; \
    done; \
    kill "$pid" 2>/dev/null || true; \
    wait "$pid" 2>/dev/null || true; \
    [ "$ok" = 1 ] || { echo "FATAL: model warmup/download did not become healthy"; exit 1; }; \
    snap="$(find /data -type d -path "*/snapshots/$CLASSIFIER_MODEL_REVISION" | head -n1)"; \
    [ -n "$snap" ] && [ -d "$snap" ] || { echo "FATAL: warmed snapshot dir not found under /data"; exit 1; }; \
    mkdir -p /models/classifier; \
    cp -rL "$snap"/. /models/classifier/; \
    chmod -R a+rX /models/classifier; \
    [ -f /models/classifier/config.json ] || { echo "FATAL: flattened model missing config.json"; exit 1; }; \
    find /data -mindepth 1 -delete; \
    echo "baked + flattened model $CLASSIFIER_MODEL_ID@$CLASSIFIER_MODEL_REVISION into /models/classifier"

# Belt-and-suspenders only — the local `--model-id` path already takes the hub
# out of the loop; these document intent and cover any Python-side helper.
ENV HF_HUB_OFFLINE=1 \
    TRANSFORMERS_OFFLINE=1

EXPOSE 8000
# ENTRYPOINT is `text-embeddings-router`; `--model-id` is the flattened LOCAL
# directory (not a hub repo id) so the load is network-free on every network
# shape. A local path carries no revision concept — the revision was pinned at
# bake time above. `--max-batch-tokens 2048` caps TEI's batch buffer: every
# guardrail window is ≤512 tokens and TEI queues a submitted batch into forward
# passes of this size, so the default 16384 is wasted pre-allocation.
# `--max-client-batch-size` stays at TEI's default 32 — the gateway chunks its
# batches to match, so a larger value would never be exercised.
# `--auto-truncate false` keeps an input over the model's 512 tokens refused
# (413), as TEI did before 1.9 made truncation its default: a guardrail scoring
# only an input's first 512 tokens would pass whatever follows them unread.
CMD ["--model-id", "/models/classifier", \
     "--port", "8000", "--hostname", "0.0.0.0", \
     "--max-batch-tokens", "2048", "--auto-truncate", "false"]
