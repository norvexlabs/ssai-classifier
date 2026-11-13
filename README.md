# ssai-protectai

A Streamscope extension: Hugging Face Text Embeddings Inference serving the ProtectAI
`deberta-v3-base-prompt-injection-v2` classifier (labels `INJECTION` / `SAFE`) on `/predict`, the
backend of the gateway's prompt-injection guardrail. The model is baked into the image, so it runs
with no network. Size the host for it: about 1 vCPU and 4 GB of RAM.

## Install

```bash
docker run --rm <registry>/ssai-protectai-installer:latest > ssai-protectai.sh
sh ssai-protectai.sh             # Docker; or: sh ssai-protectai.sh k8s install
```

The installer ends by printing the endpoint. Give it to the gateway's install:
`--set CLASSIFIER_URL=<endpoint>` (or set it later in the console, Settings → Guardrail). On Docker
the front serves it only to the addresses `CLASSIFIER_ALLOW` holds — the gateways' CIDRs.

## Develop

`docker/Dockerfile` pins TEI by digest and the model by revision. `release/ship.sh --dry-run` lints and plans; `release/ship.sh` ships the commit to the stable
channel and verifies it, with the publisher's credentials streamscopeai ships with (the script
names each).

Commits are made as the identity in `.githooks/identity`, which the hooks hold:
`git config core.hooksPath .githooks`, then set `user.name` and `user.email` from that file.
The hooks refuse a commit, a message or a push that holds a word of
Streamscope AI's private-terms lists (`~/streamscopeai/release/private-terms.txt`, and
`~/.config/streamscope/private-terms.txt`; outside this tree), and
a push that is not made as the org's GitHub App: `.git/config`'s credential helper
(`~/streamscopeai/release/github-app-token.sh`) gives it.
