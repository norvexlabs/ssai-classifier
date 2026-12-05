# ssai-classifier

A Streamscope extension: Hugging Face Text Embeddings Inference serving a prompt-injection
classifier on `/predict`, the backend of the gateway's prompt-injection guardrail. The models are
baked into the image, so it runs with no network. The install chooses which one it serves
(`CLASSIFIER_MODEL`, below); by default Horizon-Labs `prompt-injection-guard-base` (labels
`INJECTION` / `SAFE`, multilingual, inputs of up to 2048 tokens). Size the host for it: 2 vCPUs and 4 GB of RAM (§ Install).

`/info` names what is served: `served_model_name` is `<model>@<revision>`, `max_input_length` the
longest input accepted (the gateway sizes its windows from it) and `auto_truncate` is `false`: a
longer input is refused (HTTP 422), never scored on its first tokens only.

## Install

The classifier is installed with its own installer, as the gateway is, and the gateway is then
given the endpoint the installer prints. It runs on a linux/amd64 host with Docker; size that host
for it: **2 vCPUs and 4 GB of RAM** (the model reads about one token per millisecond on two cores,
and the gateway sizes its requests to its detector timeout from that — fewer cores, slower answers;
more cores, a faster one). The models are in the image: the host needs the registry, nothing else.

```bash
docker run --rm ghcr.io/norvexlabs/ssai-classifier-installer:latest > ssai-classifier.sh
sh ssai-classifier.sh             # Docker: the form asks the TLS mode, the domain, the model, the allow list
./ssai-classifier/ssai-classifier-stow status      # afterwards; also upgrade, rollback, logs classifier
```

The installer ends by printing `endpoint  https://<domain>`. That URL is what the gateway is given.

**The gateway reaches the classifier only through a domain.** An install with no TLS (loopback mode)
serves `http://127.0.0.1:8000`, which only this host's own processes reach — not the gateway's
containers, which have their own network. So install with a TLS mode and a domain, whichever host
it runs on:

| `--tls` | Certificate | When |
|---|---|---|
| `acme` | Let's Encrypt (HTTP challenge: the domain resolves publicly to the host, port 80 reachable) | a host with a public address |
| `dns-cloudflare` | Let's Encrypt over DNS (a Cloudflare API token) | a private host in a public DNS zone |
| `byo` | yours (`--cert FILE --key FILE [--ca FILE]`) | an internal PKI |
| `internal` | the front's own local CA (ECDSA P-384) | a lab, or no PKI: the gateway must trust that CA |

The front serves the classifier only to the addresses `CLASSIFIER_ALLOW` holds (CIDRs, comma
separated; empty refuses everyone): the addresses the gateway's connections come from.

### On the gateway's Docker host

The classifier and the gateway share the host, each its own install. Pick a domain that resolves,
from inside the gateway's containers, to this host's address (a DNS record, or the gateway's
`/etc/hosts`-style host entries), and allow the Docker networks the gateway's containers run on:

```bash
sh ssai-classifier.sh --tls internal --domains classifier=classifier.corp.lan \
   --set CLASSIFIER_ALLOW=172.16.0.0/12 --set CLASSIFIER_MODEL=horizon-base
```

Size the host for both: the classifier's 2 vCPUs and 4 GB come on top of the gateway's.

### On a dedicated VM

A VM of its own keeps the classifier's CPU off the gateway's: any linux/amd64 VM with Docker
(2 vCPUs, 4 GB of RAM, 10 GB of free disk for the image and its upgrades). Give it a domain that resolves to its address
for the gateways, open TCP 443 to them (and 80 for `acme`), and allow their egress addresses:

```bash
# on the VM
docker run --rm ghcr.io/norvexlabs/ssai-classifier-installer:latest > ssai-classifier.sh
sh ssai-classifier.sh --tls acme --domains classifier=classifier.example.com \
   --set CLASSIFIER_ALLOW=203.0.113.10/32,203.0.113.11/32
```

With several gateways (a Docker install and a Kubernetes one, say), list each one's egress address.
The classifier has no VM appliance of its own (the gateway's `vm create`): it is a Docker install
on a VM you run.

### On Kubernetes

```bash
sh ssai-classifier.sh k8s install --namespace guardrail --set CLASSIFIER_MODEL=horizon-base
```

It prints `http://<release>-classifier.<namespace>.svc:8000`: a gateway in the same cluster is given
that (with `networkPolicy.enabled`, list port 8000 in the gateway's `networkPolicy.extraEgress`).
The chart requests 4 GiB of memory. On another machine than amd64 (an arm64 laptop driving a
cluster) `docker run` takes that machine's own build of the installer, which runs `k8s install` and
the other `k8s` verbs, `describe`, `script` and `mirror`, and refuses the rest.

### Connecting the gateway

1. **Trust its certificate** — only for `internal` or a private `byo` CA. Read the `internal`
   front's root on the classifier's host:
   `./ssai-classifier/ssai-classifier-stow exec stowage-front -- cat /data/caddy/pki/authorities/local/root.crt`,
   and import it in the gateway's console, Settings → System → *Trusted CAs* (a running gateway
   uses it after a restart: `ssai-stow restart proxy`).
2. **List a private endpoint** — a domain resolving to a private address (the same host, a VM on
   your network, a cluster service) goes on the gateway's `extensions` egress list (Settings →
   Egress). A public one needs nothing.
3. **Set it** — an organisation administrator enters the endpoint under Settings → Guardrail (or the
   gateway's install takes `--set CLASSIFIER_URL=<endpoint>`) and presses **Test Classifier**: it
   shows the model served, its labels, how the gateway will cut text for it, and the score of a
   harmless and an injection sample.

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
