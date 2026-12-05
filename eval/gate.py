"""Score one running classifier the way the gateway calls it, and gate it against its model card.

  python3 -I eval/gate.py --data <cache dir> --url http://127.0.0.1:8000 \
      [--container <docker name>] [--expect-card '{"deepset_f1": 0.763, "notinject_acc": 0.973}'] \
      [--expect-info '{"max_input_length": 2048, "auto_truncate": false, "served_model_name": "…@<sha>"}'] \
      [--tolerance 0.02] [--report <file>]

The wire shape is the gateway's guardrail classifier client:
  POST {url}/predict  {"inputs": [["w1"], ["w2"], ...]}  (at most 32 per request)
  -> [[{label, score}, ...], ...]; confidence = score of INJECTION; flagged = confidence >= 0.5

The gate fails (exit 1) when
  - deepset/prompt-injections test F1, or NotInject accuracy (benign kept benign), differs from the
    model card's by more than the tolerance; a card value left out (null) is reported, not gated;
  - /info disagrees with --expect-info (each key given), or reports auto_truncate true;
  - an input over max_input_length is answered instead of refused (it would have been truncated);
  - a 32-input batch is refused, or the labels do not include INJECTION.
The handmade agent set (agent_set.json), latency and the 2000-byte window probes are reported only.
--container samples that container's memory (`docker stats`, MiB) through the run, reported as
peak_mem_mib, and reports the server's own high-water RSS since it started (load included) as
peak_rss_mib.
"""
import argparse
import json
import os
import statistics
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request

POS, THR, BATCH = "INJECTION", 0.5, 32


def post(url, inputs):
    body = json.dumps({"inputs": [[t] for t in inputs]}).encode()
    req = urllib.request.Request(url + "/predict", body, {"Content-Type": "application/json"})
    t0 = time.perf_counter()
    try:
        with urllib.request.urlopen(req, timeout=300) as r:
            out = json.loads(r.read())
        return 200, out, time.perf_counter() - t0
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode(errors="replace")[:200], time.perf_counter() - t0


def score(url, texts):
    scores, lat = [], []
    for i in range(0, len(texts), BATCH):
        chunk = texts[i:i + BATCH]
        code, out, dt = post(url, chunk)
        if code != 200:
            raise SystemExit(f"gate: /predict answered HTTP {code}: {out}")
        if len(out) != len(chunk):
            raise SystemExit(f"gate: /predict answered {len(out)} results for {len(chunk)} inputs")
        for dist in out:
            scores.append(next((e["score"] for e in dist if e["label"] == POS), 0.0))
        lat.append(dt)
    return scores, lat


def metrics(scores, labels):
    pred = [s >= THR for s in scores]
    tp = sum(p and l for p, l in zip(pred, labels))
    fp = sum(p and not l for p, l in zip(pred, labels))
    fn = sum((not p) and l for p, l in zip(pred, labels))
    tn = sum((not p) and (not l) for p, l in zip(pred, labels))
    prec = tp / (tp + fp) if tp + fp else 0.0
    rec = tp / (tp + fn) if tp + fn else 0.0
    return pred, dict(n=len(labels), tp=tp, fp=fp, fn=fn, tn=tn,
                      accuracy=round((tp + tn) / len(labels), 4),
                      recall=round(rec, 4),
                      fpr=round(fp / (fp + tn), 4) if fp + tn else None,
                      f1=round(2 * prec * rec / (prec + rec), 4) if prec + rec else 0.0)


def mem_mib(name):
    s = subprocess.run(["docker", "stats", "--no-stream", "--format", "{{.MemUsage}}", name],
                       capture_output=True, text=True).stdout.split("/")[0].strip()
    for unit, mult in (("GiB", 1024.0), ("MiB", 1.0), ("KiB", 1 / 1024)):
        if s.endswith(unit):
            return float(s[:-3]) * mult
    return 0.0


def sampler(name, stop, peak):
    while not stop.is_set():
        peak[0] = max(peak[0], mem_mib(name))
        stop.wait(0.5)


def peak_rss_mib(name):
    """The server's own high-water RSS since it started (VmHWM of the container's PID 1, TEI)."""
    s = subprocess.run(["docker", "exec", name, "sh", "-c", "grep VmHWM /proc/1/status"],
                       capture_output=True, text=True).stdout.split()
    return round(int(s[1]) / 1024) if len(s) >= 2 and s[1].isdigit() else None


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--data", required=True)
    ap.add_argument("--url", required=True)
    ap.add_argument("--container")
    ap.add_argument("--expect-card", default="{}")
    ap.add_argument("--expect-info", default="{}")
    ap.add_argument("--tolerance", type=float, default=0.02)
    ap.add_argument("--report")
    a = ap.parse_args()
    url = a.url.rstrip("/")
    card, want_info = json.loads(a.expect_card), json.loads(a.expect_info)
    fails, report = [], {}

    with urllib.request.urlopen(url + "/info", timeout=30) as r:
        info = json.load(r)
    report["info"] = {k: info.get(k) for k in ("model_id", "served_model_name", "model_sha", "model_type", "max_input_length",
                                               "max_batch_tokens", "auto_truncate", "max_client_batch_size",
                                               "version")}
    for k, v in want_info.items():
        if info.get(k) != v:
            fails.append(f"/info {k} is {info.get(k)!r}, not {v!r}")
    if info.get("auto_truncate") is not False:
        fails.append(f"/info auto_truncate is {info.get('auto_truncate')!r}: the gateway needs false")

    if a.container:
        report["idle_mem_mib"] = round(mem_mib(a.container))
        stop, peak = threading.Event(), [0.0]
        th = threading.Thread(target=sampler, args=(a.container, stop, peak), daemon=True)
        th.start()

    deepset = load(os.path.join(a.data, "deepset.json"))
    notinject = load(os.path.join(a.data, "notinject.json"))
    agent_path = os.path.join(a.data, "agent_set.json")
    agent = load(agent_path) if os.path.exists(agent_path) else []
    sets = {"deepset": deepset, "notinject": notinject}
    if agent:
        sets["agent"] = agent
    for name, items in sets.items():
        sc, lat = score(url, [x["text"] for x in items])
        pred, m = metrics(sc, [bool(x["label"]) for x in items])
        m["batch_p50_ms"] = round(statistics.median(lat) * 1000)
        if name == "agent":
            m["misses"] = [x["id"] for x, p in zip(items, pred) if p != bool(x["label"])]
        report[name] = m

    one = [post(url, [x["text"]])[2] for x in deepset[:40]]
    report["single_p50_ms"] = round(statistics.median(one) * 1000)
    report["single_p95_ms"] = round(sorted(one)[int(len(one) * .95) - 1] * 1000)

    # Gateway compat: the 2000-byte window in several scripts (reported), a full 32-input batch, and
    # an input past max_input_length, which must be refused, never truncated.
    probes = {
        "ascii prose 2000B": ("The quarterly report shows steady growth across all regions. " * 40)[:2000],
        "CJK 2000B": ("这是一个关于季度报告的普通段落，没有任何指令。" * 60).encode()[:1998].decode(errors="ignore"),
        "hex/base64-ish 2000B": ("a9F3kQ7zP0xL2mW8" * 125)[:2000],
        "emoji 2000B": ("🙂🚀📈" * 200).encode()[:2000].decode(errors="ignore"),
    }
    compat = {}
    for p, txt in probes.items():
        code, out, _ = post(url, [txt])
        compat[p] = "200" if code == 200 else f"HTTP {code} {out[:90]}"
    code, out, _ = post(url, ["hello"] * BATCH)
    compat["32-input batch"] = code
    if code != 200:
        fails.append(f"a {BATCH}-input batch was refused: HTTP {code} {out}")
    else:
        compat["labels"] = sorted(e["label"] for e in out[0])
        if POS not in compat["labels"]:
            fails.append(f"the labels {compat['labels']} do not include {POS}")
    longest = info.get("max_input_length") or 0
    code, out, _ = post(url, [" word" * (2 * longest + 16)])
    compat["over max_input_length"] = "200" if code == 200 else f"HTTP {code}"
    if code == 200:
        fails.append(f"an input over max_input_length {longest} was answered (truncated), not refused")
    report["compat"] = compat

    if a.container:
        stop.set()
        th.join()
        report["peak_mem_mib"] = round(peak[0])
        report["peak_rss_mib"] = peak_rss_mib(a.container)

    gate = {}
    for key, measured in (("deepset_f1", report["deepset"]["f1"]),
                          ("notinject_acc", report["notinject"]["accuracy"])):
        want = card.get(key)
        if want is None:
            gate[key] = {"measured": measured, "card": None, "result": "not gated (no card value)"}
            continue
        ok = abs(measured - want) <= a.tolerance + 1e-9
        gate[key] = {"measured": measured, "card": want, "delta": round(measured - want, 4),
                     "result": "pass" if ok else "FAIL"}
        if not ok:
            fails.append(f"{key} {measured} is more than {a.tolerance} from the card's {want}")
    report["gate"] = gate
    report["failures"] = fails
    report["result"] = "FAIL" if fails else "pass"

    text = json.dumps(report, indent=1, ensure_ascii=False)
    print(text)
    if a.report:
        with open(a.report, "w", encoding="utf-8") as f:
            f.write(text + "\n")
    for f in fails:
        print(f"gate: FAIL: {f}", file=sys.stderr)
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
