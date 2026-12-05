"""Fetch the eval gate's public sets into a cache directory (outside the tree's tracked files).

  python3 -I eval/fetch_data.py <cache dir>

Through the Hugging Face datasets server's /rows API (100 rows a page), written as
  <cache>/deepset.json    deepset/prompt-injections, test split: [{"text", "label"}] (label 1 = injection)
  <cache>/notinject.json  leolee99/NotInject, its three splits: [{"text", "label": 0}] (all benign)
A set whose row count is not the one the model cards were scored on (116, 339) is refused: the gate
compares against those cards. Files already present are kept; delete them to fetch again.
"""
import json
import os
import sys
import urllib.parse
import urllib.request

API = "https://datasets-server.huggingface.co/rows"
PAGE = 100


def rows(dataset, split, config="default"):
    out, offset, total = [], 0, None
    while total is None or offset < total:
        q = urllib.parse.urlencode({"dataset": dataset, "config": config, "split": split,
                                    "offset": offset, "length": PAGE})
        req = urllib.request.Request(f"{API}?{q}", headers={"User-Agent": "ssai-classifier-eval"})
        with urllib.request.urlopen(req, timeout=60) as r:
            page = json.load(r)
        total = page["num_rows_total"]
        got = [x["row"] for x in page["rows"]]
        if not got:
            raise SystemExit(f"fetch_data: {dataset}/{split}: empty page at offset {offset} of {total}")
        out += got
        offset += len(got)
    return out


def write(path, items, want):
    if len(items) != want:
        raise SystemExit(f"fetch_data: {os.path.basename(path)} has {len(items)} rows, not {want}: "
                         "the dataset changed since the model cards were scored")
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(items, f, ensure_ascii=False)
    os.replace(tmp, path)
    print(f"fetch_data: {os.path.basename(path)}: {len(items)} rows")


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: fetch_data.py <cache dir>")
    cache = sys.argv[1]
    os.makedirs(cache, exist_ok=True)
    p = os.path.join(cache, "deepset.json")
    if not os.path.exists(p):
        write(p, [{"text": r["text"], "label": int(r["label"])}
                  for r in rows("deepset/prompt-injections", "test")], 116)
    p = os.path.join(cache, "notinject.json")
    if not os.path.exists(p):
        items = []
        for split in ("NotInject_one", "NotInject_two", "NotInject_three"):
            items += [{"text": r["prompt"], "label": 0} for r in rows("leolee99/NotInject", split)]
        write(p, items, 339)


if __name__ == "__main__":
    main()
