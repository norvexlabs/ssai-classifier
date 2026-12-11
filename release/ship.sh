#!/usr/bin/env bash
# Ship the release HEAD names (the top CHANGELOG version) to ghcr.io/norvexlabs on the stable
# channel, then verify it — with the publisher's credentials streamscopeai ships with:
#
#   STOWAGE_PUSH_TOKEN       a GitHub token with write:packages (and delete:packages, for prune)
#                            of a norvexlabs member: default the `gh` login's token
#   STREAMSCOPE_SIGNING_KEY  the release-2027-p384 cosign key: default the contents of
#                            $SIGNING_KEY_FILE (~/.config/streamscope/signing/release-2027-p384.key)
#   COSIGN_PASSWORD          its password: default empty, as the key has none
#   STOWAGE_COSIGN           a cosign v3 (Stowage signs OCI referrers, which v2 does not read
#                            back): default the one on PATH when it is v3
#
# Machine-local settings (a STOWAGE_COSIGN of this host's) go in
# ${XDG_CONFIG_HOME:-~/.config}/streamscope/ship.env, read first when it exists: never in the tree.
#   STOWAGE                  default ~/stowage/bin/stowage, at the version stowage.lock pins
#
#   release/ship.sh [--dry-run]     --dry-run: lint and plan only, nothing pushed
#
# Nothing is printed of a credential. A release is exactly its commit: the tree must be clean,
# on main, and the commit pushed to origin.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STOWAGE="${STOWAGE:-$HOME/stowage/bin/stowage}"
KEY_FILE="${SIGNING_KEY_FILE:-$HOME/.config/streamscope/signing/release-2027-p384.key}"
LOCAL_ENV="${XDG_CONFIG_HOME:-$HOME/.config}/streamscope/ship.env"
# shellcheck disable=SC1090
[ ! -f "$LOCAL_ENV" ] || . "$LOCAL_ENV"
DRY=false
case "${1:-}" in --dry-run) DRY=true ;; "") ;; *) echo "usage: release/ship.sh [--dry-run]" >&2; exit 2 ;; esac

die() { echo "ship: $*" >&2; exit 1; }

[ -x "$STOWAGE" ] || die "no stowage at $STOWAGE (set STOWAGE)"
cd "$ROOT"

# A release ships the presets stowage.yaml's build args name (images.classifier.args: PRESETS and
# DEFAULT_MODEL). They must be docker/Dockerfile's ARG defaults, so a plain `docker build` is the
# release's image, and each must be a preset file of docker/presets, or nothing ships.
for k in PRESETS DEFAULT_MODEL; do
  arg=$(sed -n "s/^      $k: *\"\{0,1\}\([^\"]*\)\"\{0,1\} *\$/\1/p" stowage.yaml)
  dflt=$(sed -n "s/^ARG $k=\"\{0,1\}\([^\"]*\)\"\{0,1\}\$/\1/p" docker/Dockerfile)
  if [ -z "$arg" ] || [ "$arg" != "$dflt" ]; then
    die "$k differs: stowage.yaml args '$arg', docker/Dockerfile ARG default '$dflt'"
  fi
done
presets=$(sed -n 's/^ARG PRESETS="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' docker/Dockerfile)
default=$(sed -n 's/^ARG DEFAULT_MODEL=//p' docker/Dockerfile)
for p in $presets; do
  [ -f "docker/presets/$p.env" ] || die "PRESETS names $p, and there is no docker/presets/$p.env"
done
case " $presets " in *" $default "*) ;; *) die "DEFAULT_MODEL $default is not one of PRESETS ($presets)" ;; esac

[ "$(git rev-parse --abbrev-ref HEAD)" = main ] || die "HEAD is not main"
[ -z "$(git status --porcelain)" ] || die "the tree has uncommitted or untracked changes"
git fetch -q origin main 2>/dev/null || true
git merge-base --is-ancestor HEAD origin/main 2>/dev/null \
  || die "HEAD is not on origin/main: push it first (git push)"

"$STOWAGE" -C . lint
"$STOWAGE" -C . plan --channel stable
$DRY && exit 0

if [ -z "${STOWAGE_PUSH_TOKEN:-}" ]; then
  STOWAGE_PUSH_TOKEN="$(gh auth token 2>/dev/null)" || die "no STOWAGE_PUSH_TOKEN and no gh login"
fi
if [ -z "${STREAMSCOPE_SIGNING_KEY:-}" ]; then
  [ -r "$KEY_FILE" ] || die "no STREAMSCOPE_SIGNING_KEY and cannot read $KEY_FILE"
  STREAMSCOPE_SIGNING_KEY="$(cat "$KEY_FILE")"
fi
COSIGN_PASSWORD="${COSIGN_PASSWORD-}"
if [ -z "${STOWAGE_COSIGN:-}" ]; then
  cosign version 2>/dev/null | grep -q 'GitVersion: *v3\.' \
    || die "no cosign v3 on PATH: set STOWAGE_COSIGN (in $LOCAL_ENV)"
  STOWAGE_COSIGN="$(command -v cosign)"
fi
export STOWAGE_PUSH_TOKEN STREAMSCOPE_SIGNING_KEY COSIGN_PASSWORD STOWAGE_COSIGN
# Builds and scans go on disk, never the tmpfs /tmp.
export TMPDIR="${TMPDIR_SHIP:-$HOME/.cache/stowage-ship}"
mkdir -p "$TMPDIR"

"$STOWAGE" -C . ship --channel stable
"$STOWAGE" -C . verify --channel stable
