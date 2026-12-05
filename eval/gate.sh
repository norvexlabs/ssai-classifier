#!/usr/bin/env bash
# The eval gate for one detector preset, against a running classifier built from it:
#
#   eval/gate.sh <preset> <url> [container]     e.g. eval/gate.sh horizon-base http://127.0.0.1:18000 cls
#
# Fetches the public sets once into eval/.cache (git-ignored; EVAL_CACHE moves it), then runs
# eval/gate.py with the preset's model-card values (CARD_DEEPSET_F1, CARD_NOTINJECT_ACC; an empty one
# is reported, not gated) and the /info the build must serve: max_input_length = MAX_INPUT_TOKENS,
# auto_truncate false, served_model_name = MODEL_ID@MODEL_REVISION. The report is written to
# $EVAL_CACHE/report-<preset>.json. Exits non-zero when the gate fails.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
die() { echo "gate: $*" >&2; exit 2; }
[ $# -ge 2 ] || die "usage: eval/gate.sh <preset> <url> [container]"
preset=$1 url=$2 container=${3:-}
case $preset in *[!a-z0-9-]*) die "a preset id is lowercase letters, digits and dashes: $preset" ;; esac
file="$ROOT/presets/$preset.env"
[ -f "$file" ] || die "no preset $preset"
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
args=(--data "$cache" --url "$url" --expect-card "$card" --expect-info "$info"
      --report "$cache/report-$preset.json")
[ -z "$container" ] || args+=(--container "$container")
exec python3 -I "$ROOT/eval/gate.py" "${args[@]}"
