#!/usr/bin/env bash
# Build the classifier image with the detector presets named (docker/presets/<preset>.env), locally:
#
#   release/build-preset.sh [<preset>…] [--default <preset>] [--tag T] [--gpu <arch>]
#   release/build-preset.sh --list
#
# With no preset it builds the shipped ones (docker/Dockerfile's PRESETS default:
# horizon-base horizon-small protectai-v2), as a release does. The image serves the one
# CLASSIFIER_MODEL names at run time; --default sets the one it serves without it (default: the
# Dockerfile's DEFAULT_MODEL when listed, else the first preset named). The tag defaults to
# ssai-classifier:<the presets, joined by '+'> (ssai-classifier:presets for the shipped set).
# wolf-defender is a local build only: `release/build-preset.sh wolf-defender`.
#
# --gpu <arch> builds on TEI's CUDA server for that GPU generation (turing, ampere, a10, ada,
# hopper; the digests are docker/Dockerfile's) with the models' safetensors weights in place of
# their ONNX export. NOT shipped and NOT tested: no GPU here, and no preset's scores or RAM were
# measured on one.
#
# Nothing is pushed: a release ships what stowage.yaml's images.classifier.args name through
# release/ship.sh. Extra `docker build` options go in BUILD_OPTS (e.g. BUILD_OPTS=--no-cache).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIR="$ROOT/docker/presets"
DF="$ROOT/docker/Dockerfile"
die() { echo "build-preset: $*" >&2; exit 1; }
usage() { sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
dfarg() { sed -n "s/^ARG $1=\"\{0,1\}\([^\"]*\)\"\{0,1\}\$/\1/p" "$DF" | head -n1; }
# The CUDA servers, as docker/Dockerfile lists them in its header.
gpu_image() { sed -n "s/^#   $1 \{1,\}\(ghcr\.io\/huggingface\/text-embeddings-inference:[^ ]*@sha256:[0-9a-f]\{64\}\)\$/\1/p" "$DF"; }

presets=() tag='' default='' gpu=''
while [ $# -gt 0 ]; do
  case $1 in
    -h|--help) usage ;;
    --list) for f in "$DIR"/*.env; do basename "$f" .env; done; exit 0 ;;
    --tag) [ $# -ge 2 ] || usage; tag=$2; shift 2 ;;
    --default) [ $# -ge 2 ] || usage; default=$2; shift 2 ;;
    --gpu) [ $# -ge 2 ] || usage; gpu=$2; shift 2 ;;
    -*) die "unknown option $1" ;;
    *) presets+=("$1"); shift ;;
  esac
done
if [ ${#presets[@]} -eq 0 ]; then
  read -r -a presets <<<"$(dfarg PRESETS)"
  [ ${#presets[@]} -gt 0 ] || die "docker/Dockerfile names no ARG PRESETS default"
  tag=${tag:-ssai-classifier:presets}
fi

seen=" "
for p in "${presets[@]}"; do
  case $p in ""|-*|*[!a-z0-9-]*) die "a preset id is lowercase letters, digits and dashes: $p" ;; esac
  [[ $seen != *" $p "* ]] || die "$p is named twice"
  seen+="$p "
  file="$DIR/$p.env"
  [ -f "$file" ] || die "no preset $p (release/build-preset.sh --list)"
  # The preset is KEY=VALUE lines; read in a subshell so it sets nothing else here. The build
  # checks the same, before it bakes anything.
  vals=$(MODEL_ID='' MODEL_REVISION='' MAX_INPUT_TOKENS='' MAX_BATCH_TOKENS=''
    # shellcheck disable=SC1090
    . "$file"; printf '%s\n' "$MODEL_ID" "$MODEL_REVISION" "$MAX_INPUT_TOKENS" "$MAX_BATCH_TOKENS")
  { read -r model; read -r rev; read -r maxin; read -r maxbatch; } <<<"$vals"
  [ -n "$model" ] || die "$file sets no MODEL_ID"
  [[ $rev =~ ^[0-9a-f]{40}$ ]] || die "$file: MODEL_REVISION must be a full 40-hex commit, not '$rev'"
  [[ $maxin =~ ^[0-9]+$ && $maxbatch =~ ^[0-9]+$ ]] || die "$file: MAX_INPUT_TOKENS / MAX_BATCH_TOKENS must be numbers"
  (( maxbatch >= maxin )) || die "$file: MAX_BATCH_TOKENS $maxbatch < MAX_INPUT_TOKENS $maxin"
  echo "build-preset: $p = $model@$rev (max input $maxin, batch tokens $maxbatch)" >&2
done

if [ -z "$default" ]; then
  d=$(dfarg DEFAULT_MODEL)
  if [[ $seen == *" $d "* ]]; then default=$d; else default=${presets[0]}; fi
fi
[[ $seen == *" $default "* ]] || die "--default $default is not one of the presets named (${presets[*]})"
tag=${tag:-ssai-classifier:$(IFS=+; echo "${presets[*]}")}

args=(--build-arg "PRESETS=${presets[*]}" --build-arg "DEFAULT_MODEL=$default")
if [ -n "$gpu" ]; then
  img=$(gpu_image "$gpu")
  if [ -z "$img" ] || [ "$gpu" = cpu ]; then die "--gpu takes turing, ampere, a10, ada or hopper, not '$gpu'"; fi
  echo "build-preset: GPU build ($gpu: $img), safetensors weights — not shipped, not tested" >&2
  args+=(--build-arg "TEI_IMAGE=$img" --build-arg WEIGHTS=safetensors)
fi

echo "build-preset: ${presets[*]} (default $default) -> $tag" >&2
# shellcheck disable=SC2086
exec docker build ${BUILD_OPTS:-} "${args[@]}" -t "$tag" -f "$DF" "$ROOT/docker"
