#!/usr/bin/env bash
# Build the classifier image for one detector preset (presets/<preset>.env), locally:
#
#   release/build-preset.sh <preset> [tag]      tag: default ssai-classifier:<preset>
#   release/build-preset.sh --list
#
# It reads the preset's MODEL_ID, MODEL_REVISION, MAX_INPUT_TOKENS and MAX_BATCH_TOKENS and passes
# them to docker/Dockerfile as build args. Nothing is pushed: a release ships what
# stowage.yaml's images.classifier.args name (the default preset) through release/ship.sh.
# Extra `docker build` options go in BUILD_OPTS (e.g. BUILD_OPTS=--no-cache).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
die() { echo "build-preset: $*" >&2; exit 1; }

case "${1:-}" in
  ""|-h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
  --list) for f in "$ROOT"/presets/*.env; do basename "$f" .env; done; exit 0 ;;
esac
preset=$1
tag=${2:-ssai-classifier:$preset}
case $preset in *[!a-z0-9-]*) die "a preset id is lowercase letters, digits and dashes: $preset" ;; esac
file="$ROOT/presets/$preset.env"
[ -f "$file" ] || die "no preset $preset (release/build-preset.sh --list)"

# The preset is KEY=VALUE lines; read in a subshell so it sets nothing else here.
vals=$(MODEL_ID='' MODEL_REVISION='' MAX_INPUT_TOKENS='' MAX_BATCH_TOKENS=''
  # shellcheck disable=SC1090
  . "$file"; printf '%s\n' "$MODEL_ID" "$MODEL_REVISION" "$MAX_INPUT_TOKENS" "${MAX_BATCH_TOKENS:-$MAX_INPUT_TOKENS}")
{ read -r model; read -r rev; read -r maxin; read -r maxbatch; } <<<"$vals"
[ -n "$model" ] || die "$file sets no MODEL_ID"
[[ $rev =~ ^[0-9a-f]{40}$ ]] || die "$file: MODEL_REVISION must be a full 40-hex commit, not '$rev'"
[[ $maxin =~ ^[0-9]+$ && $maxbatch =~ ^[0-9]+$ ]] || die "$file: MAX_INPUT_TOKENS / MAX_BATCH_TOKENS must be numbers"
(( maxbatch >= maxin )) || die "$file: MAX_BATCH_TOKENS $maxbatch < MAX_INPUT_TOKENS $maxin"

echo "build-preset: $preset -> $tag ($model@$rev, max input $maxin, batch tokens $maxbatch)" >&2
# shellcheck disable=SC2086
exec docker build ${BUILD_OPTS:-} \
  --build-arg "MODEL_ID=$model" \
  --build-arg "MODEL_REVISION=$rev" \
  --build-arg "MAX_INPUT_TOKENS=$maxin" \
  --build-arg "MAX_BATCH_TOKENS=$maxbatch" \
  -t "$tag" -f "$ROOT/docker/Dockerfile" "$ROOT/docker"
