# syntax=docker/dockerfile:1
# A self-hosted prompt-injection classifier for the gateway's guardrail. Serves
# Hugging Face Text Embeddings Inference's (TEI) text-classification API
# (`/predict {"inputs":[["…"]]}` → `[[{label,score}]…]`). The models are baked
# into the image at build time, so it runs with no network at all.
#
# Detector presets. presets/<id>.env (in this build context) names a model:
# MODEL_ID, MODEL_REVISION (a full commit), MAX_INPUT_TOKENS and MAX_BATCH_TOKENS.
# The image bakes every preset PRESETS lists, each into /models/<id>/, and serves
# one of them: the one CLASSIFIER_MODEL names when the container starts (the
# installer's input of that name), DEFAULT_MODEL when it is unset or empty. The
# ARG defaults below are what a release ships, the three shipped presets with
# horizon-base the default: keep them equal to stowage.yaml's
# images.classifier.args, which a release builds with (release/ship.sh refuses a
# difference). `release/build-preset.sh` builds other selections locally. Every
# shipped preset is Apache-2.0 and not gated (no HF token at build), and names its
# positive label INJECTION, which the guardrail reads.
#
# wolf-defender is a local build only (`release/build-preset.sh wolf-defender`):
# its repo has no root onnx/model.onnx, so TEI cannot serve it through the ONNX
# backend the shipped presets are measured on.
#
# CPU or GPU. TEI_IMAGE is the server the image runs: TEI 1.10.1 for CPU by
# default (what a release ships), or one of TEI's CUDA builds of the same
# release, one per GPU generation, pinned by digest below and chosen with
# `release/build-preset.sh --gpu <arch>` (not shipped, not tested here). The
# models are always baked by the CPU build (stage `model`: its warm-up needs no
# GPU), then copied in. The CPU server reads a model's ONNX export; the CUDA
# server reads its safetensors weights, so WEIGHTS says which the bake keeps
# (onnx | safetensors).
#   cpu      ghcr.io/huggingface/text-embeddings-inference:cpu-1.10.1@sha256:65757d88b73e0a897d63716e4069116e90789b3dd7524dab420133f175e3718f
#   turing   ghcr.io/huggingface/text-embeddings-inference:turing-1.10.1@sha256:da7cd8662ddae9c41ee65f299e043cb808df1874d9f8ffc583444b236911f687
#   ampere   ghcr.io/huggingface/text-embeddings-inference:1.10.1@sha256:67706e8d2162821a8afa0daf33f4118bb0279e61e3650d3d296e5fe71775264c
#   a10      ghcr.io/huggingface/text-embeddings-inference:86-1.10.1@sha256:097109eeac801e1ddc330d555261715a504517b2b8a9f3c7e30c0a5262d0c0c6
#   ada      ghcr.io/huggingface/text-embeddings-inference:89-1.10.1@sha256:03ac3b0267c70c205532c74123a2b5c88c2c5560807884f4642e5b433bf4147a
#   hopper   ghcr.io/huggingface/text-embeddings-inference:hopper-1.10.1@sha256:fdce4cf43d04c91722dd59cd71f90ee373e4cffcd5c51a92d3ccb16a16ee1457
ARG TEI_IMAGE=ghcr.io/huggingface/text-embeddings-inference:cpu-1.10.1@sha256:65757d88b73e0a897d63716e4069116e90789b3dd7524dab420133f175e3718f
ARG WEIGHTS=onnx
ARG PRESETS="horizon-base horizon-small protectai-v2"
ARG DEFAULT_MODEL=horizon-base

FROM ghcr.io/huggingface/text-embeddings-inference:cpu-1.10.1@sha256:65757d88b73e0a897d63716e4069116e90789b3dd7524dab420133f175e3718f AS model

# Pinned for reproducible, tamper-evident builds — bump deliberately (in the
# preset's file). MAX_INPUT_TOKENS is the longest input the server accepts: /info
# reports it as max_input_length, and the gateway sizes its windows from it.
# MAX_BATCH_TOKENS is TEI's batch buffer, what the RAM is sized by: at least
# MAX_INPUT_TOKENS (with truncation off TEI refuses to start otherwise).
ARG PRESETS
ARG DEFAULT_MODEL
ARG WEIGHTS
ENV HUGGINGFACE_HUB_CACHE=/data
COPY presets/ /presets/

# Every preset is checked before any is baked: DEFAULT_MODEL one of PRESETS, each
# listed once, its file there, a repo id, a 40-hex revision, numeric token
# counts, batch tokens at least the max input.
#
# Then each is baked in turn. Pre-download the model with TEI's own loader
# (guarantees the exact on-disk layout TEI reads back), then flatten the warmed
# HF-cache snapshot into a plain local directory at /models/<preset>. The runtime
# MODEL_ID points at that local path, NOT the HF repo id — so TEI loads purely
# from disk and never resolves the repo/revision over the network.
#
# The warm-up cache under /data is emptied once each flatten is verified, before
# the next preset: `cp -rL` dereferences the snapshot's symlinks into real files,
# so leaving /data behind ships the weights TWICE. The base image declares no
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
# The weights the server reads, and only those. For the CUDA server the
# safetensors file is fetched at the pinned revision and checked against the
# SHA-256 the hub publishes for it (its X-Linked-Etag, the LFS object id); the
# ONNX export the CPU warm-up fetched is dropped. For the CPU server the ONNX
# export stays and no safetensors is kept.
#
# Last, /models/<preset>/preset.env records what the entrypoint serves it with:
# SERVED_MODEL_NAME (`<repo id>@<revision>`) and MAX_BATCH_TOKENS.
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
RUN <<'SH'
set -eu
fail() { echo "FATAL: $*" >&2; exit 1; }
get() { sed -n "s/^$2=//p" "/presets/$1.env" | tail -n1; }
num() { case $2 in ''|*[!0-9]*) fail "presets/$1.env: $3 must be a number, not '$2'" ;; esac; }

list=$(echo $PRESETS)
[ -n "$list" ] || fail "PRESETS is empty"
case " $list " in *" $DEFAULT_MODEL "*) ;; *) fail "DEFAULT_MODEL '$DEFAULT_MODEL' is not one of PRESETS ($list)" ;; esac
case $WEIGHTS in onnx|safetensors) ;; *) fail "WEIGHTS is onnx or safetensors, not '$WEIGHTS'" ;; esac
seen=" "
for p in $list; do
    case $p in *[!a-z0-9-]*|-*) fail "a preset id is lowercase letters, digits and dashes: '$p'" ;; esac
    case $seen in *" $p "*) fail "PRESETS lists $p twice" ;; esac
    seen="$seen$p "
    [ -f "/presets/$p.env" ] || fail "no preset file presets/$p.env"
    echo "$(get "$p" MODEL_ID)" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*$' \
        || fail "presets/$p.env: MODEL_ID must be a hub repo id <owner>/<name>, not '$(get "$p" MODEL_ID)'"
    echo "$(get "$p" MODEL_REVISION)" | grep -Eq '^[0-9a-f]{40}$' \
        || fail "presets/$p.env: MODEL_REVISION must be a full 40-hex commit, not '$(get "$p" MODEL_REVISION)'"
    maxin=$(get "$p" MAX_INPUT_TOKENS); num "$p" "$maxin" MAX_INPUT_TOKENS
    batch=$(get "$p" MAX_BATCH_TOKENS); num "$p" "$batch" MAX_BATCH_TOKENS
    [ "$batch" -ge "$maxin" ] || fail "presets/$p.env: MAX_BATCH_TOKENS $batch < MAX_INPUT_TOKENS $maxin"
done

for p in $list; do
    id=$(get "$p" MODEL_ID); rev=$(get "$p" MODEL_REVISION)
    maxin=$(get "$p" MAX_INPUT_TOKENS); batch=$(get "$p" MAX_BATCH_TOKENS)
    m=/models/$p
    echo "baking $p: $id@$rev"

    text-embeddings-router --model-id "$id" --revision "$rev" --port 8000 &
    pid=$!
    ok=0
    for _ in $(seq 1 150); do
        if curl -sf http://127.0.0.1:8000/health >/dev/null 2>&1; then ok=1; break; fi
        sleep 2
    done
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    [ "$ok" = 1 ] || fail "$p: model warmup/download did not become healthy"

    snap="$(find /data -type d -path "*/snapshots/$rev" | head -n1)"
    [ -n "$snap" ] && [ -d "$snap" ] || fail "$p: warmed snapshot dir not found under /data"
    mkdir -p "$m"
    cp -rL "$snap"/. "$m"/
    cfg=$m/config.json
    [ -f "$cfg" ] || fail "$p: flattened model missing config.json"
    mpe() { sed -n 's/.*"max_position_embeddings"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$cfg" | head -n1; }
    declared="$(mpe)"
    [ -n "$declared" ] || fail "$p: config.json declares no max_position_embeddings"
    if [ "$declared" -gt "$maxin" ]; then
        sed -i "s/\"max_position_embeddings\"[[:space:]]*:[[:space:]]*$declared\([^0-9]\)/\"max_position_embeddings\": $maxin\1/" "$cfg"
        now="$(mpe)"
        [ "$now" = "$maxin" ] || fail "$p: config.json max_position_embeddings is $now after the rewrite, not $maxin"
        echo "$p: config.json max_position_embeddings $declared -> $now"
    elif [ "$declared" -lt "$maxin" ]; then
        fail "$p: MAX_INPUT_TOKENS $maxin exceeds the model's own $declared"
    fi
    find /data -mindepth 1 -delete

    case $WEIGHTS in
    onnx)
        [ -f "$m/onnx/model.onnx" ] || [ -f "$m/model.safetensors" ] || fail "$p: no weights the CPU server reads" ;;
    safetensors)
        if [ ! -f "$m/model.safetensors" ]; then
            url="https://huggingface.co/$id/resolve/$rev/model.safetensors"
            want="$(curl -fsSI "$url" | tr -d '\r' | sed -n 's/^x-linked-etag: *"\{0,1\}\([0-9a-f]\{64\}\)"\{0,1\}$/\1/Ip' | head -n1)"
            [ -n "$want" ] || fail "$p: the hub publishes no SHA-256 for $url"
            curl -fsSL -o "$m/model.safetensors" "$url"
            echo "$want  $m/model.safetensors" | sha256sum -c -
        fi
        rm -rf "$m/onnx" ;;
    esac

    printf '%s\n' "# $p: written by the build from presets/$p.env, read by classifier-serve" \
        "SERVED_MODEL_NAME=$id@$rev" "MAX_INPUT_TOKENS=$maxin" "MAX_BATCH_TOKENS=$batch" > "$m/preset.env"
    chmod -R a+rX "$m"
    echo "baked + flattened $p ($id@$rev) into $m: $(du -sh --apparent-size "$m" | cut -f1)"
done
SH

FROM ${TEI_IMAGE}

# The base's packages fall behind their security fixes between TEI releases
# (openssl, brotli, perl…): take them at build, so the audit gate passes on what
# the distribution has fixed. The release records the result by digest, and an
# unchanged Dockerfile reuses the published image: move PACKAGES_AS_OF to take the
# distribution's newer fixes (it is part of the RUN, so the layer cache misses too).
ARG PACKAGES_AS_OF=2026-12-17
RUN set -eu; \
    echo "packages as of ${PACKAGES_AS_OF}"; \
    apt-get update; \
    DEBIAN_FRONTEND=noninteractive apt-get -y upgrade --no-install-recommends; \
    apt-get clean; rm -rf /var/lib/apt/lists/*

ARG DEFAULT_MODEL
COPY --from=model /models /models

# Belt-and-suspenders only — the local model path already takes the hub out of
# the loop; these document intent and cover any Python-side helper.
ENV HF_HUB_OFFLINE=1 \
    TRANSFORMERS_OFFLINE=1

# The server's settings, through the environment variables TEI's options read
# (`text-embeddings-router --help` names each). An option on the command line
# wins over its variable, so `docker run <image> --max-batch-tokens 4096`
# changes that one setting and keeps the rest (as does `-e MAX_BATCH_TOKENS=4096`).
#   CLASSIFIER_DEFAULT_MODEL: the preset served when CLASSIFIER_MODEL is unset or
#     empty. The entrypoint sets the model's own settings from the preset's
#     preset.env (below), so the image sets none of them:
#       MODEL_ID: /models/<preset>, the flattened LOCAL directory (not a hub repo
#         id), so the load is network-free on every network shape. A local path
#         carries no revision concept — the revision was pinned at bake time.
#       SERVED_MODEL_NAME: `<repo id>@<revision>`, which /info reports as
#         served_model_name (its model_id is the local path, its model_sha null),
#         so a caller can tell which model and revision it is talking to.
#       MAX_BATCH_TOKENS: TEI queues a submitted batch into forward passes of up
#         to this many tokens; its default 16384 is wasted pre-allocation (and
#         RAM) when every window is at most MAX_INPUT_TOKENS.
#   AUTO_TRUNCATE=false keeps an input over MAX_INPUT_TOKENS refused (HTTP 422,
#     measured on 1.10.1), as TEI did before 1.9 made truncation its default: a guardrail scoring
#     only an input's first tokens would pass whatever follows them unread. The
#     gateway also asks for that on every request.
#   TOKENIZATION_WORKERS=2: TEI starts one tokenizer per CPU core by default,
#     each holding its own copy of the tokenizer — on a 24-core host that took
#     Horizon base from about 2.0 to 3.4 GiB idle. Two keep the RAM the same on
#     any host (2.3 GiB idle there) and keep up with the model, which is the
#     bottleneck; the forward pass still uses every core it is given.
#   PORT: the base image sets 80.
# `--max-client-batch-size` stays at TEI's default 32 — the gateway chunks its
# batches to match, so a larger value would never be exercised.
ENV CLASSIFIER_DEFAULT_MODEL=${DEFAULT_MODEL} \
    AUTO_TRUNCATE=false \
    TOKENIZATION_WORKERS=2 \
    PORT=8000

# The entrypoint picks the model: CLASSIFIER_MODEL, else CLASSIFIER_DEFAULT_MODEL,
# one of the presets baked under /models (anything else — a name the image does
# not hold, a path — is refused, naming the ones it holds). It sets MODEL_ID to
# that preset's directory and SERVED_MODEL_NAME and MAX_BATCH_TOKENS from its
# preset.env, unless the container's environment already sets those two.
#
# The listen address is the one setting passed as an option: TEI reads it from
# HOSTNAME, which the container runtime sets to the container's own name, so an
# image ENV cannot hold it. The entrypoint gives `--hostname 0.0.0.0` (or
# $CLASSIFIER_LISTEN) and then the container's arguments, so arguments add to or
# override the settings above and never drop the listen address. (`--hostname`
# among the arguments is refused by TEI as a repeated option: set
# CLASSIFIER_LISTEN instead.)
COPY --chmod=0755 <<'SH' /usr/local/bin/classifier-serve
#!/bin/sh
set -eu
model=${CLASSIFIER_MODEL:-${CLASSIFIER_DEFAULT_MODEL:-}}
baked() { for f in /models/*/preset.env; do d=${f%/preset.env}; printf ' %s' "${d##*/}"; done; }
case $model in
""|-*|*[!a-z0-9-]*) ok=false ;;
*) if [ -f "/models/$model/preset.env" ]; then ok=true; else ok=false; fi ;;
esac
if ! $ok; then
    echo "classifier-serve: CLASSIFIER_MODEL '$model' is not a model this image holds; set it to one of:$(baked)" >&2
    exit 64
fi
get() { sed -n "s/^$1=//p" "/models/$model/preset.env" | tail -n1; }
MODEL_ID=/models/$model
SERVED_MODEL_NAME=${SERVED_MODEL_NAME:-$(get SERVED_MODEL_NAME)}
MAX_BATCH_TOKENS=${MAX_BATCH_TOKENS:-$(get MAX_BATCH_TOKENS)}
export MODEL_ID SERVED_MODEL_NAME MAX_BATCH_TOKENS
echo "classifier-serve: serving $model ($SERVED_MODEL_NAME)" >&2
exec text-embeddings-router --hostname "${CLASSIFIER_LISTEN:-0.0.0.0}" "$@"
SH

EXPOSE 8000
ENTRYPOINT ["/usr/local/bin/classifier-serve"]
CMD []
