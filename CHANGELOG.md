# Changelog

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
This project uses [Calendar Versioning](https://calver.org/) (`YYYY.M.MICRO`).

## [2026.10.1]

### Added
- The ssai-protectai extension: Text Embeddings Inference serving a prompt-injection classifier (ProtectAI deberta-v3-base-prompt-injection-v2, baked in) on `/predict`, for a gateway's guardrail. Installed on Docker or Kubernetes with
  `ssai-protectai-stow`, which prints the endpoint to give the gateway's install
  (`--set CLASSIFIER_URL=…`).
