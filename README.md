# ssai-classifier

A Streamscope extension: Hugging Face Text Embeddings Inference serving a prompt-injection
classifier on `/predict`, the backend of the gateway's prompt-injection guardrail. The model is
baked into the image, so it runs with no network. By default it is Horizon-Labs
`prompt-injection-guard-base` (labels `INJECTION` / `SAFE`, multilingual, inputs of up to 2048
tokens); the other detector presets are built the same way (Develop). Size the host for it: about
1 vCPU and 4 GB of RAM.

`/info` names what is served: `served_model_name` is `<model>@<revision>`, `max_input_length` the
longest input accepted (the gateway sizes its windows from it) and `auto_truncate` is `false`: a
longer input is refused (HTTP 422), never scored on its first tokens only.

## Install

```bash
docker run --rm <registry>/ssai-classifier-installer:latest > ssai-classifier.sh
sh ssai-classifier.sh             # Docker; or: sh ssai-classifier.sh k8s install
```

The classifier runs on linux/amd64 hosts: a Docker install takes one. On another machine (an arm64
laptop driving a cluster) `docker run` takes that machine's own build of the installer, which runs
`k8s install` and the other `k8s` verbs, `describe`, `script` and `mirror`, and refuses the rest.

The installer ends by printing the endpoint. Give it to the gateway's install:
`--set CLASSIFIER_URL=<endpoint>` (or set it later in the console, Settings → Guardrail). On Docker
the front serves it only to the addresses `CLASSIFIER_ALLOW` holds — the gateways' CIDRs.

## Develop

`docker/Dockerfile` pins TEI by digest and the model by revision. `release/ship.sh --dry-run` lints and plans; `release/ship.sh` ships the commit to the stable
channel and verifies it, with the publisher's credentials streamscopeai ships with (the script
names each). A release ships the default preset alone: `stowage.yaml` names its model as the image's build
args (`images.classifier.args`), equal to `presets/horizon-base.env` and the Dockerfile's `ARG`
defaults, which `release/ship.sh` checks before anything else.

### Detector presets

`presets/<id>.env` names a model (`MODEL_ID`, `MODEL_REVISION` a full commit), the longest input it
is served with (`MAX_INPUT_TOKENS`), TEI's batch buffer (`MAX_BATCH_TOKENS`), a memory request and
limit, and its model card's scores (`CARD_*`, which the eval gate holds it to); its header gives
the source, license, labels and measured sizes. A ModernBERT model declares 8192 tokens; the build
rewrites its `config.json` to `MAX_INPUT_TOKENS`, which keeps it to ~2 GB of RAM instead of ~9 GB
(the Dockerfile says why).

```bash
release/build-preset.sh --list
release/build-preset.sh horizon-base                 # tags ssai-classifier:horizon-base
release/build-preset.sh protectai-v2 my/classifier:pa
```

| preset | model | max input | image (compressed) | peak RSS, measured | memory request / limit | deepset F1 / NotInject acc. (card; measured) |
| --- | --- | --- | --- | --- | --- | --- |
| `horizon-base` (default) | Horizon-Labs/prompt-injection-guard-base, 308M | 2048 | 1.4 GB | 2.0 GiB | 3Gi / 4Gi | 0.763 / 0.973; 0.776 / 0.971 |
| `horizon-small` | Horizon-Labs/prompt-injection-guard-small, 141M | 2048 | not built | not measured | 3Gi / 4Gi | 0.737 / 0.965 |
| `wolf-defender` | patronus-studio/wolf-defender-prompt-injection, 308M | 2048 | not built | not measured | 3Gi / 4Gi | 0.667 / 0.968 |
| `protectai-v2` | protectai/deberta-v3-base-prompt-injection-v2 | 512 | 0.9 GB | 1.2 GiB | 2Gi / 3Gi | 0.537 / 0.563; 0.537 / 0.572 |

Measured on 2026-12-05 in a container with `--memory 4g --cpus 2`, through the eval gate. All are
Apache-2.0 and ungated. Wolf Defender names its other label `BENIGN`, not `SAFE`; the guardrail
reads `INJECTION`, which every preset has. The chart's `resources` and the compose `mem_limit` are
sized for the default; set them from the preset's `MEMORY_*` for another.

Arguments to the container add to or override TEI's settings (`docker run <image>
--max-client-batch-size 16`): the image sets them through TEI's environment variables, which an
option overrides; the listen address is the entrypoint's (`CLASSIFIER_LISTEN`, default `0.0.0.0`).

### Eval gate

`eval/gate.sh <preset> <url> [container]` scores a running build of the preset as the gateway calls
it and fails when its deepset/prompt-injections test F1 or NotInject accuracy is more than 0.02 from
its model card's, when `/info` is not the preset's (`max_input_length`, `auto_truncate` false,
`served_model_name`), or when an input over `max_input_length` is answered. With a container name it
reports the server's peak RSS. The sets are fetched once from the Hugging Face datasets server into
`eval/.cache` (git-ignored); the report goes there too. Python runs with `-I`, standard library only.

```bash
release/build-preset.sh horizon-base
docker run -d --name cls --memory 4g --cpus 2 -p 127.0.0.1:18000:8000 ssai-classifier:horizon-base
eval/gate.sh horizon-base http://127.0.0.1:18000 cls
docker rm -f cls
```

Commits are made as the identity in `.githooks/identity`, which the hooks hold:
`git config core.hooksPath .githooks`, then set `user.name` and `user.email` from that file.
The hooks refuse a commit, a message or a push that holds a word of
Streamscope AI's private-terms lists (`~/streamscopeai/release/private-terms.txt`, and
`~/.config/streamscope/private-terms.txt`; outside this tree), and
a push that is not made as the org's GitHub App: `.git/config`'s credential helper
(`~/streamscopeai/release/github-app-token.sh`) gives it.
