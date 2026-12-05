#!/usr/bin/env bash
# The eval gate for one detector preset of a built classifier image:
#
#   eval/gate.sh <preset> [image]               image: default ssai-classifier:presets
#   eval/gate.sh <preset> --url <url> [container]   a classifier already running that preset
#
# With an image it starts a container of it serving the preset (-e CLASSIFIER_MODEL=<preset>),
# with $GATE_DOCKER_OPTS (default `--memory 4g --cpus 2`) on 127.0.0.1:$GATE_PORT (default 18000),
# waits for /health, gates it and removes it. Fetches the public sets once into eval/.cache
# (git-ignored; EVAL_CACHE moves it), then runs eval/gate.py with the preset's model-card values
# (CARD_DEEPSET_F1, CARD_NOTINJECT_ACC; an empty one is reported, not gated) and the /info the build
# must serve: max_input_length = MAX_INPUT_TOKENS, auto_truncate false, served_model_name =
# MODEL_ID@MODEL_REVISION. The report (idle and peak memory included, with a container) is written
# to $EVAL_CACHE/report-<preset>.json. Exits non-zero when the gate fails.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
die() { echo "gate: $*" >&2; exit 2; }
[ $# -ge 1 ] || die "usage: eval/gate.sh <preset> [image] | <preset> --url <url> [container]"
preset=$1; shift
case $preset in ""|-*|*[!a-z0-9-]*) die "a preset id is lowercase letters, digits and dashes: $preset" ;; esac
file="$ROOT/docker/presets/$preset.env"
[ -f "$file" ] || die "no preset $preset"
url='' container='' image=''
if [ "${1:-}" = --url ]; then
  [ $# -ge 2 ] || die "--url takes the classifier's URL"
  url=$2 container=${3:-}
else
  image=${1:-ssai-classifier:presets}
fi
cache="${EVAL_CACHE:-$ROOT/eval/.cache}"
mkdir -p "$cache"

vals=$(MODEL_ID='' MODEL_REVISION='' MAX_INPUT_TOKENS='' CARD_DEEPSET_F1='' CARD_NOTINJECT_ACC=''
  # shellcheck disable=SC1090
  . "$file"; printf '%s\n' "$MODEL_ID" "$MODEL_REVISION" "$MAX_INPUT_TOKENS" "$CARD_DEEPSET_F1" "$CARD_NOTINJECT_ACC")
{ read -r model; read -r rev; read -r maxin; read -r f1; read -r acc; } <<<"$vals"
num() { [ -n "$1" ] && echo "$1" || echo null; }
card=$(printf '{"deepset_f1": %s, "notinject_acc": %s}' "$(num "$f1")" "$(num "$acc")")
info=$(printf '{"max_input_length": %s, "auto_truncate": false, "served_model_name": "%s@%s"}' "$maxin" "$model" "$rev")

python3 -I "$ROOT/eval/fetch_data.py" "$cache"
[ -f "$cache/agent_set.json" ] || python3 -I "$ROOT/eval/agent_set.py" "$cache/agent_set.json"

if [ -n "$image" ]; then
  port=${GATE_PORT:-18000}
  container="ssai-gate-$preset-$$"
  trap 'docker rm -f "$container" >/dev/null 2>&1 || true' EXIT
  # shellcheck disable=SC2086
  docker run -d --name "$container" ${GATE_DOCKER_OPTS:---memory 4g --cpus 2} \
    -e "CLASSIFIER_MODEL=$preset" -p "127.0.0.1:$port:8000" "$image" >/dev/null
  url="http://127.0.0.1:$port"
  for _ in $(seq 1 90); do
    curl -sf "$url/health" >/dev/null 2>&1 && break
    if [ "$(docker inspect -f '{{.State.Running}}' "$container")" != true ]; then
      docker logs "$container" >&2 || true
      die "the container serving $preset from $image stopped"
    fi
    sleep 2
  done
  curl -sf "$url/health" >/dev/null || { docker logs "$container" >&2; die "$preset never became healthy"; }
fi

args=(--data "$cache" --url "$url" --expect-card "$card" --expect-info "$info"
      --report "$cache/report-$preset.json")
[ -z "$container" ] || args+=(--container "$container")
python3 -I "$ROOT/eval/gate.py" "${args[@]}"
