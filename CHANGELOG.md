# Changelog

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
This project uses [Calendar Versioning](https://calver.org/) (`YYYY.M.MICRO`).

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
