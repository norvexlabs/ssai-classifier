# Changelog

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
This project uses [Calendar Versioning](https://calver.org/) (`YYYY.M.MICRO`).

## [Unreleased]

### Changed
- Renamed ssai-classifier (was ssai-protectai), as it serves several detector models: the
  images, the installer (`ssai-classifier-stow`) and the Helm chart carry the new name.
- The classifier is now Horizon-Labs prompt-injection-guard-base (multilingual, Apache-2.0), in place
  of ProtectAI deberta-v3-base-prompt-injection-v2: fewer false alarms on benign text that reads
  like an instruction (NotInject accuracy 0.97, was 0.57) and more injections caught (deepset test
  F1 0.78, was 0.54). It takes inputs of up to 2048 tokens (was 512); a longer one is still refused,
  never truncated. It needs about 2 GB of RAM (was 1.3 GB): the 4 GB limit stays.
- `/info` names the model and revision served, as `served_model_name`.

### Added
- Detector presets (`presets/`): Horizon base (the default) and small, Wolf Defender and ProtectAI
  v2, each built with `release/build-preset.sh`, and an eval gate (`eval/gate.sh`) that holds a
  build to its model card's scores.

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
