# ssai-classifier

A Streamscope extension: Hugging Face Text Embeddings Inference serving a prompt-injection
classifier on `/predict`, the backend of the gateway's prompt-injection guardrail. The models are
baked into the image, so it runs with no network. The install chooses which one it serves
(`CLASSIFIER_MODEL`, below); by default Horizon-Labs `prompt-injection-guard-base` (labels
`INJECTION` / `SAFE`, multilingual, inputs of up to 2048 tokens). Size the host for it: about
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

### Choosing a model

The image holds three detector models; the install's `CLASSIFIER_MODEL` input chooses the one
served, on Docker and Kubernetes (`sh ssai-classifier.sh --set CLASSIFIER_MODEL=horizon-small`, or
`k8s install --set …`). An install that names another model does not start: the container exits
saying which it holds. Each labels its positive class `INJECTION`, which the guardrail reads.

| `CLASSIFIER_MODEL` | model | languages | max input (tokens) | RAM, peak resident | deepset F1 | NotInject accuracy |
| --- | --- | --- | --- | --- | --- | --- |
| `horizon-base` (default) | Horizon-Labs/prompt-injection-guard-base, 308M | multilingual | 2048 | 2.3 GiB | 0.776 | 0.971 |
| `horizon-small` | Horizon-Labs/prompt-injection-guard-small, 141M | multilingual | 2048 | 1.2 GiB | 0.737 | 0.965 |
| `protectai-v2` | protectai/deberta-v3-base-prompt-injection-v2 | English | 512 | 1.3 GiB | 0.537 | 0.572 |

Measured on 2026-12-05 through the eval gate (Develop), from the released image's build: the RAM on
a 24-core host with no CPU limit (under a 2-CPU limit, 2.1 / 1.1 / 1.3 GiB). deepset F1 is on
deepset/prompt-injections' test set (injections caught); NotInject accuracy is the share of benign
text that reads like an instruction left unflagged (false alarms avoided). The scores are each model
card's, within 0.02. `horizon-base` catches the most and alarms least; `horizon-small` scores close
to it in half the RAM; `protectai-v2` is the model this extension served before, kept for
continuity. The compose `mem_limit` and the chart's `resources` (4 GiB) fit every one.

## Develop

`docker/Dockerfile` pins TEI by digest and each model by revision. `release/ship.sh --dry-run`
lints and plans; `release/ship.sh` ships the commit to the stable channel and verifies it, with the
publisher's credentials streamscopeai ships with (the script names each). A release ships one image
of the shipped presets: `stowage.yaml` names them as the image's build args
(`images.classifier.args`: `PRESETS`, and `DEFAULT_MODEL`, the one served without
`CLASSIFIER_MODEL`), equal to the Dockerfile's `ARG` defaults, each a file of `docker/presets` —
which `release/ship.sh` checks before anything else.

### Detector presets

`docker/presets/<id>.env` names a model (`MODEL_ID`, `MODEL_REVISION` a full commit), the longest
input it is served with (`MAX_INPUT_TOKENS`), TEI's batch buffer (`MAX_BATCH_TOKENS`), a memory
request and limit, and its model card's scores (`CARD_*`, which the eval gate holds it to); its
header gives the source, license, labels and measured sizes. The image bakes each preset `PRESETS`
lists into `/models/<id>` (one at a time, the download cache emptied between them) with a
`preset.env` of what it is served with; its entrypoint serves `CLASSIFIER_MODEL`'s, else
`DEFAULT_MODEL`'s. The build refuses a `DEFAULT_MODEL` not listed and a missing or invalid preset
file. A ModernBERT model declares 8192 tokens; the build rewrites its `config.json` to
`MAX_INPUT_TOKENS`, which keeps it to ~2 GB of RAM instead of ~9 GB (the Dockerfile says why).

```bash
release/build-preset.sh --list
release/build-preset.sh                              # the shipped three, tags ssai-classifier:presets
release/build-preset.sh horizon-small --tag my/classifier:small
release/build-preset.sh wolf-defender                # a local build only
```

The shipped image is 2.6 GB compressed, 3.3 GB unpacked: the models are 2.4 GB of it (ONNX
weights hardly compress). `wolf-defender` (patronus-studio/wolf-defender-prompt-injection, 308M;
card deepset F1 0.667, NotInject 0.968) is a local build only, not in the release: its repo has no
root `onnx/model.onnx`, so TEI serves it through another backend than the shipped presets', not
measured here.

`release/build-preset.sh --gpu <turing|ampere|a10|ada|hopper>` builds on TEI's CUDA server of that
GPU generation (pinned in the Dockerfile) with the models' safetensors weights (checked against the
hub's SHA-256) in place of their ONNX export. It is not shipped and not tested: no GPU was at hand,
and no score or RAM figure above holds for it.

Arguments to the container add to or override TEI's settings (`docker run <image>
--max-client-batch-size 16`): the image sets them through TEI's environment variables, which an
option overrides; the listen address is the entrypoint's (`CLASSIFIER_LISTEN`, default `0.0.0.0`).
The entrypoint sets `MODEL_ID`, `SERVED_MODEL_NAME` and `MAX_BATCH_TOKENS` from the chosen preset;
`-e MAX_BATCH_TOKENS=4096` (or `SERVED_MODEL_NAME`) given to the container wins.

### Eval gate

`eval/gate.sh <preset> [image]` starts the image (default `ssai-classifier:presets`) serving the
preset (`CLASSIFIER_MODEL=<preset>`, under `--memory 4g --cpus 2`, or `GATE_DOCKER_OPTS`), scores it
as the gateway calls it and fails when its deepset/prompt-injections test F1 or NotInject accuracy is more than 0.02 from
its model card's, when `/info` is not the preset's (`max_input_length`, `auto_truncate` false,
`served_model_name`), or when an input over `max_input_length` is answered. It reports the server's
idle and peak memory. `eval/gate.sh <preset> --url <url> [container]` gates one already running. The sets are fetched once from the Hugging Face datasets server into
`eval/.cache` (git-ignored); the report goes there too. Python runs with `-I`, standard library only.

```bash
release/build-preset.sh
for p in horizon-base horizon-small protectai-v2; do eval/gate.sh $p; done
```

Commits are made as the identity in `.githooks/identity`, which the hooks hold:
`git config core.hooksPath .githooks`, then set `user.name` and `user.email` from that file.
The hooks refuse a commit, a message or a push that holds a word of
Streamscope AI's private-terms lists (`~/streamscopeai/release/private-terms.txt`, and
`~/.config/streamscope/private-terms.txt`; outside this tree), and
a push that is not made as the org's GitHub App: `.git/config`'s credential helper
(`~/streamscopeai/release/github-app-token.sh`) gives it.
