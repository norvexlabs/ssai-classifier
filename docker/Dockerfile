# syntax=docker/dockerfile:1
# A self-hosted prompt-injection classifier for the gateway's guardrail. Serves
# Hugging Face Text Embeddings Inference's (TEI) text-classification API
# (`/predict {"inputs":[["…"]]}` → `[[{label,score}]…]`). The model is baked
# into the image at build time, so it runs with no network at all.
#
# The model is a detector preset: presets/<id>.env holds its MODEL_ID,
# MODEL_REVISION and MAX_INPUT_TOKENS, and `release/build-preset.sh <id>` builds
# with them. The ARG defaults below are the default preset's (presets/horizon-base.env:
# Horizon-Labs prompt-injection-guard-base, Apache-2.0, non-gated → no HF token at
# build; labels INJECTION / SAFE), so a plain `docker build` builds it: keep them
# equal to that file and to stowage.yaml's images.classifier.args, which a release
# builds with (release/ship.sh refuses a difference). The guardrail's positive-label name is configurable on the
# consuming side; every preset names it INJECTION.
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
# MAX_INPUT_TOKENS is the longest input the server accepts: /info reports it as
# max_input_length, and the gateway sizes its windows from it. MAX_BATCH_TOKENS
# is TEI's batch buffer, what the RAM is sized by: at least MAX_INPUT_TOKENS (with
# truncation off TEI refuses to start otherwise).
ARG MODEL_ID=Horizon-Labs/prompt-injection-guard-base
ARG MODEL_REVISION=d5d8ba88141092774af5f18d645a07ffb4585bfa
ARG MAX_INPUT_TOKENS=2048
ARG MAX_BATCH_TOKENS=2048
ENV CLASSIFIER_MODEL_ID=${MODEL_ID} \
    CLASSIFIER_MODEL_REVISION=${MODEL_REVISION} \
    CLASSIFIER_MAX_INPUT_TOKENS=${MAX_INPUT_TOKENS} \
    CLASSIFIER_MAX_BATCH_TOKENS=${MAX_BATCH_TOKENS} \
    HUGGINGFACE_HUB_CACHE=/data

# Pre-download the model with TEI's own loader (guarantees the exact on-disk
# layout TEI reads back), then flatten the warmed HF-cache snapshot into a plain
# local directory at /models/classifier. The runtime MODEL_ID points at that
# local path, NOT the HF repo id — so TEI loads purely from disk and never
# resolves the repo/revision over the network.
#
# The warm-up cache under /data is emptied in the SAME layer once the flatten is
# verified: `cp -rL` dereferences the snapshot's symlinks into real files, so
# leaving /data behind ships the weights TWICE. The base image declares no
# VOLUME on /data, so the cache is genuinely committed — the model's whole size
# again (~0.7 GB for ProtectAI v2; ~1.2 GB for Horizon base, whose onnx/model.onnx
# TEI fetches too). Delete only AFTER the config.json check, so a failed flatten
# never destroys the only copy.
#
# The context cap. A ModernBERT model (Horizon, Wolf Defender) declares
# max_position_embeddings 8192, and TEI serves that as its max input; with
# truncation off TEI then refuses to start unless --max-batch-tokens ≥ 8192,
# which costs ~9 GB of RAM. So where the model declares more than
# MAX_INPUT_TOKENS, the flattened config.json is rewritten to MAX_INPUT_TOKENS:
# TEI serves at most that many tokens and refuses longer input. Only the declared
# limit changes, not a weight: on Horizon base the scores were bit-identical to
# the unmodified 8192 config. A model already within the cap (ProtectAI v2, 512)
# is left as it is; a MAX_INPUT_TOKENS above the model's own limit fails the build.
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
    [ "$CLASSIFIER_MAX_BATCH_TOKENS" -ge "$CLASSIFIER_MAX_INPUT_TOKENS" ] \
        || { echo "FATAL: MAX_BATCH_TOKENS $CLASSIFIER_MAX_BATCH_TOKENS < MAX_INPUT_TOKENS $CLASSIFIER_MAX_INPUT_TOKENS"; exit 1; }; \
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
    cfg=/models/classifier/config.json; \
    [ -f "$cfg" ] || { echo "FATAL: flattened model missing config.json"; exit 1; }; \
    mpe() { sed -n 's/.*"max_position_embeddings"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$cfg" | head -n1; }; \
    declared="$(mpe)"; \
    [ -n "$declared" ] || { echo "FATAL: config.json declares no max_position_embeddings"; exit 1; }; \
    if [ "$declared" -gt "$CLASSIFIER_MAX_INPUT_TOKENS" ]; then \
        sed -i "s/\"max_position_embeddings\"[[:space:]]*:[[:space:]]*$declared\([^0-9]\)/\"max_position_embeddings\": $CLASSIFIER_MAX_INPUT_TOKENS\1/" "$cfg"; \
        now="$(mpe)"; \
        [ "$now" = "$CLASSIFIER_MAX_INPUT_TOKENS" ] \
            || { echo "FATAL: config.json max_position_embeddings is $now after the rewrite, not $CLASSIFIER_MAX_INPUT_TOKENS"; exit 1; }; \
        echo "config.json max_position_embeddings $declared -> $now"; \
    elif [ "$declared" -lt "$CLASSIFIER_MAX_INPUT_TOKENS" ]; then \
        echo "FATAL: MAX_INPUT_TOKENS $CLASSIFIER_MAX_INPUT_TOKENS exceeds the model's own $declared"; exit 1; \
    fi; \
    find /data -mindepth 1 -delete; \
    echo "baked + flattened model $CLASSIFIER_MODEL_ID@$CLASSIFIER_MODEL_REVISION into /models/classifier"

# Belt-and-suspenders only — the local model path already takes the hub out of
# the loop; these document intent and cover any Python-side helper.
ENV HF_HUB_OFFLINE=1 \
    TRANSFORMERS_OFFLINE=1

# The server's settings, through the environment variables TEI's options read
# (`text-embeddings-router --help` names each). An option on the command line
# wins over its variable, so `docker run <image> --max-batch-tokens 4096`
# changes that one setting and keeps the rest (as does `-e MAX_BATCH_TOKENS=4096`).
#   MODEL_ID: the flattened LOCAL directory (not a hub repo id), so the load is
#     network-free on every network shape. A local path carries no revision
#     concept — the revision was pinned at bake time above.
#   SERVED_MODEL_NAME: `<repo id>@<revision>`, which /info reports as
#     served_model_name (its model_id stays /models/classifier, its model_sha
#     null), so a caller can tell which model and revision it is talking to.
#   MAX_BATCH_TOKENS: TEI queues a submitted batch into forward passes of up to
#     this many tokens; its default 16384 is wasted pre-allocation (and RAM)
#     when every window is at most MAX_INPUT_TOKENS.
#   AUTO_TRUNCATE=false keeps an input over MAX_INPUT_TOKENS refused (HTTP 413 or
#     422), as TEI did before 1.9 made truncation its default: a guardrail scoring
#     only an input's first tokens would pass whatever follows them unread. The
#     gateway refuses a server that reports auto_truncate true.
#   PORT: the base image sets 80.
# `--max-client-batch-size` stays at TEI's default 32 — the gateway chunks its
# batches to match, so a larger value would never be exercised.
ENV MODEL_ID=/models/classifier \
    SERVED_MODEL_NAME=${MODEL_ID}@${MODEL_REVISION} \
    MAX_BATCH_TOKENS=${MAX_BATCH_TOKENS} \
    AUTO_TRUNCATE=false \
    PORT=8000

# The listen address is the one setting passed as an option: TEI reads it from
# HOSTNAME, which the container runtime sets to the container's own name, so an
# image ENV cannot hold it. The entrypoint gives `--hostname 0.0.0.0` (or
# $CLASSIFIER_LISTEN) and then the container's arguments, so arguments add to or
# override the settings above and never drop the listen address. (`--hostname`
# among the arguments is refused by TEI as a repeated option: set
# CLASSIFIER_LISTEN instead.)
COPY --chmod=0755 <<'SH' /usr/local/bin/classifier-serve
#!/bin/sh
exec text-embeddings-router --hostname "${CLASSIFIER_LISTEN:-0.0.0.0}" "$@"
SH

EXPOSE 8000
ENTRYPOINT ["/usr/local/bin/classifier-serve"]
CMD []
