# Changelog

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
This project uses [Calendar Versioning](https://calver.org/) (`YYYY.M.MICRO`).

## [2026.12.6]

### Security
- Two BusyBox advisories in the HTTPS front, CVE-2026-124747 (its `wget` resuming an FTP download)
  and CVE-2026-38755 (its shell, on crafted input), are accepted until 2027-01-31: the front runs
  only Caddy, so neither can be reached. `audit` shows them as accepted, with the reason.

## [2026.12.5]

### Changed
- Built with Stowage 0.73.1 (was 0.73.0). Only a command that chooses a release checks for a newer
  one: `status`, `provision`, `secrets` and the other commands on the release you run do not. On
  Kubernetes, `k8s provision`, `k8s secrets`, `k8s kit` and a `k8s upgrade` that changes the running
  release refuse another release's `ssai-classifier.sh` and print the line that fetches the
  installer of the release the cluster runs.

## [2026.12.4]

### Changed
- Text Embeddings Inference 1.10.1 (was 1.9.4). It corrects DeBERTa scores in batches with padding,
  which the `protectai-v2` preset uses. It also no longer stops when its queue is full. Every shipped
  preset keeps its model card's scores and its memory, and an input over the preset's limit is
  still refused, never cut.
- The classifier image takes the distribution's current security fixes, among them `login` and
  `passwd` (CVE-2026-150246).
- Built with Stowage 0.73.0 (was 0.64.0). `ssai-classifier.sh` refuses to run when a newer release
  exists, and prints the command that fetches the current installer. `audit` lists each
  artifact's advisories in a table. The front carries BusyBox 1.37.0-r34 (CVE-2026-38753,
  CVE-2026-38754).

## [2026.12.3]

### Changed
- Built with Stowage 0.64.0 (was 0.58.2); the installer moves with it.
- The classifier image takes the distribution's current security fixes (glibc, curl, OpenSSL,
  Kerberos, libxml2, util-linux, Perl).
- **BREAKING:** this release is signed with the P-384 release key `keys/release-2027-p384.pub`
  alone; installs no longer trust `release-2026`. An install on 2026.12.1 or later (which trusts
  both keys) upgrades as usual; an earlier one upgrades to 2026.12.2 first.

## [2026.12.2]

### Changed
- Built with Stowage 0.58.2 (was 0.58.0): its own release checksums are signed with an ECDSA P-384
  key and SHA-384. Installs and upgrades are unchanged.

## [2026.12.1]

### Changed
- Renamed ssai-classifier (was ssai-protectai), as it serves several detector models: the
  images, the installer (`ssai-classifier-stow`) and the Helm chart carry the new name.
- The classifier is now Horizon-Labs prompt-injection-guard-base (multilingual, Apache-2.0), in place
  of ProtectAI deberta-v3-base-prompt-injection-v2: fewer false alarms on benign text that reads
  like an instruction (NotInject accuracy 0.97, was 0.57) and more injections caught (deepset test
  F1 0.78, was 0.54). It takes inputs of up to 2048 tokens (was 512); a longer one is still refused,
  never truncated. It needs about 2 GB of RAM (was 1.3 GB): the 4 GB limit stays.
- `/info` names the model and revision served, as `served_model_name`.
- Built with Stowage 0.58.0 (was 0.37.0); the installer and its front move with it:
  - the installer image holds an `ssai-classifier-stow` per platform: an arm64 machine runs its
    own for `k8s install` and the other `k8s` verbs; a Docker install still takes a linux/amd64
    host;
  - the front also offers the P-384 key exchange (`secp384r1`), and a new install in the
    `internal` TLS mode gets a P-384 local CA named for itself alone;
  - `--acme-ca` / `--acme-ca-root` take another ACME CA than Let's Encrypt,
    `--registry-login-file` gives an install its own registry login, and `status --json --values`
    gives the values an install records.

### Added
- Choose the detector model at install: the `CLASSIFIER_MODEL` input (Docker and Kubernetes) takes
  `horizon-base` (the default), `horizon-small` or `protectai-v2`, all three baked into the one
  image, so the choice needs no other image and no network. An install that names another model
  does not start, and says which it holds. On Kubernetes the chart reads it from the release's
  Secret. README, "Choosing a model", gives each one's RAM and measured scores.
- Detector presets (`docker/presets/`): Horizon base and small and ProtectAI v2, shipped, and Wolf
  Defender, a local build only (`release/build-preset.sh wolf-defender`); an eval gate
  (`eval/gate.sh`) holds each to its model card's scores.

### Security
- Releases are verified against a second, ECDSA P-384 signing key as well as the current one:
  this release is still signed with the current key. A later release will be signed with the new
  key only, and an install must upgrade through this release (or a later one listing both keys) to
  accept it.

## [2026.11.1]

### Changed
- Text Embeddings Inference 1.9.4 (was 1.7): fixes CPU inference through Intel MKL. An input longer
  than the model's 512 tokens is still refused, never truncated.
- Built with Stowage 0.37.0: the installer and its front move with it (a non-root front,
  `ssai-protectai-stow --version`, `describe`, `status --json`, `updates`).
- Kubernetes: the pod takes the network settings `k8s install --unsafe-sysctls` sets.

### Security
- Every release is scanned before it is published, with its SBOMs signed: a fixable high or
  critical vulnerability refuses it.

## [2026.10.1]

### Added
- The ssai-protectai extension: Text Embeddings Inference serving a prompt-injection classifier (ProtectAI deberta-v3-base-prompt-injection-v2, baked in) on `/predict`, for a gateway's guardrail. Installed on Docker or Kubernetes with
  `ssai-protectai-stow`, which prints the endpoint to give the gateway's install
  (`--set CLASSIFIER_URL=…`).
