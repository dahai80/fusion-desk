#!/usr/bin/env python3
"""Deterministic benchmark analysis. Aggregation and confidence
intervals are computed in code, never inferred. The analyzer refuses
missing samples, unequal conditions across products, unlabelled
estimates, and leadership claims without a measured comparator."""

import json
import statistics
import sys


def fail(msg: str) -> None:
    print(f"error: {msg}", file=sys.stderr)
    sys.exit(1)


def load(path: str) -> dict:
    with open(path) as f:
        data = json.load(f)
    for key in ("product", "conditions", "samples"):
        if key not in data:
            fail(f"{path}: missing '{key}'")
    samples = data["samples"]
    if not samples:
        fail(f"{path}: no metrics present")
    for name, values in samples.items():
        if not values:
            fail(f"{path}: metric '{name}' has no samples")
    for name, est in (data.get("estimates") or {}).items():
        if not (isinstance(est, dict) and est.get("source") and "verified" in est):
            fail(f"{path}: estimate '{name}' must carry source and verified labels")
    return data


def ci95(values: list[float]) -> tuple[float, float]:
    if len(values) < 2:
        return (values[0], values[0])
    se = statistics.stdev(values) / len(values) ** 0.5
    mean = statistics.mean(values)
    return (mean - 1.96 * se, mean + 1.96 * se)


def summarize(data: dict) -> dict:
    out = {"product": data["product"], "metrics": {}}
    for name, values in data["samples"].items():
        lo, hi = ci95([float(v) for v in values])
        out["metrics"][name] = {
            "n": len(values),
            "median": statistics.median([float(v) for v in values]),
            "p95": sorted(float(v) for v in values)[min(len(values) - 1, int(0.95 * (len(values) - 1)))],
            "ci95": [round(lo, 3), round(hi, 3)],
        }
    return out


def main() -> None:
    args = sys.argv[1:]
    claim = "--claim-leading" in args
    out_path = args[args.index("--out") + 1] if "--out" in args else None
    metric = None
    if claim:
        idx = args.index("--claim-leading")
        if idx + 1 < len(args) and not args[idx + 1].startswith("-"):
            metric = args[idx + 1]
        if not metric:
            fail("--claim-leading requires a metric name")
    paths = [a for a in args if a.endswith(".json") and a != out_path]

    if not paths:
        fail("usage: analyze.py <results.json>... [--claim-leading <metric>] [--out report.md]")

    results = [load(p) for p in paths]
    base = results[0]["conditions"]
    for r in results[1:]:
        if r["conditions"] != base:
            fail(f"unequal conditions between {results[0]['product']} and {r['product']}: {r['conditions']} vs {base}")

    summaries = [summarize(r) for r in results]
    lines = ["# Benchmark report", "", f"Conditions: {json.dumps(base, sort_keys=True)}", ""]
    for s in summaries:
        lines.append(f"## {s['product']}")
        lines.append("")
        lines.append("| metric | n | median | p95 | 95% CI |")
        lines.append("|---|---|---|---|---|")
        for name, m in s["metrics"].items():
            lines.append(f"| {name} | {m['n']} | {m['median']} | {m['p95']} | {m['ci95']} |")
        lines.append("")

    if claim:
        measured = [s for s in summaries[1:] if metric and metric in s["metrics"]]
        if not metric:
            fail("--claim-leading requires a metric name")
        if not measured:
            fail("leadership cannot be claimed: no comparator measured this metric")
        mine = summaries[0]["metrics"].get(metric)
        if not mine:
            fail(f"metric '{metric}' not present in the primary product's samples")
        others_best = min(m["median"] for m in (s["metrics"][metric] for s in measured))
        if mine["median"] >= others_best:
            fail(f"leadership not supported: median {mine['median']} is not better than comparator {others_best}")
        if mine["ci95"][1] >= others_best:
            print(f"warning: {metric} leadership is within the 95% CI of the comparator", file=sys.stderr)
        lines.append(f"Leading on {metric}: measured against {len(measured)} comparator(s) under equal conditions.")

    report = "\n".join(lines) + "\n"
    if out_path:
        with open(out_path, "w") as f:
            f.write(report)
    else:
        sys.stdout.write(report)


if __name__ == "__main__":
    main()
