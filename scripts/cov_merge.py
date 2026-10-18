#!/usr/bin/env python3
"""Merge per-run functional coverage dumps written by rv_coverage (uvm/rv_coverage.sv).

    scripts/cov_merge.py cov/*.cov

Each dump is named <test>_<seed>.cov and holds lines of the form
    bin <group>:<value...> <hits>
    illegal <group>:<value...> <hits>

Prints merged coverage per group, per-test contribution and every uncovered
bin, writes cov/coverage_report.txt, and exits 1 unless coverage is 100% with
no illegal-bin hits.
"""
import collections
import os
import re
import sys


def load(path):
    bins, illegal = {}, {}
    with open(path) as f:
        for line in f:
            kind, name, count = line.split()
            (bins if kind == "bin" else illegal)[name] = int(count)
    return bins, illegal


def pct(n, d):
    return 100.0 * n / d if d else 0.0


def main(paths):
    if not paths:
        sys.exit("no coverage files given")

    merged = collections.Counter()
    illegal = collections.Counter()
    per_test = collections.defaultdict(collections.Counter)   # test -> merged bins
    per_run = collections.defaultdict(list)                   # test -> [run %]
    bin_order = []

    for path in sorted(paths):
        test = re.sub(r"_\d+\.cov$", "", os.path.basename(path))
        bins, ill = load(path)
        if not bin_order:
            bin_order = list(bins)
        merged.update(bins)
        illegal.update(ill)
        per_test[test].update(bins)
        per_run[test].append(pct(sum(1 for c in bins.values() if c), len(bins)))

    groups = collections.OrderedDict()
    for name in bin_order:
        groups.setdefault(name.split(":")[0], []).append(name)

    out = []
    covered = sum(1 for b in bin_order if merged[b])
    out.append(f"Merged functional coverage over {len(paths)} runs: "
               f"{covered}/{len(bin_order)} bins ({pct(covered, len(bin_order)):.1f}%)")
    out.append("")
    out.append(f"  {'group':<18} {'covered':>9} {'min hits':>9}")
    for g, names in groups.items():
        c = sum(1 for b in names if merged[b])
        out.append(f"  {g:<18} {c:>4}/{len(names):<4} {min(merged[b] for b in names):>9}")
    out.append("")
    out.append(f"  {'test':<22} {'runs':>5} {'run avg':>8} {'run min':>8} {'merged':>8}")
    for test in sorted(per_test):
        runs = per_run[test]
        m = sum(1 for b in bin_order if per_test[test][b])
        out.append(f"  {test:<22} {len(runs):>5} {sum(runs)/len(runs):>7.1f}% "
                   f"{min(runs):>7.1f}% {pct(m, len(bin_order)):>7.1f}%")

    missing = [b for b in bin_order if not merged[b]]
    if missing:
        out.append("")
        out.append("Uncovered bins:")
        out.extend(f"  {b}" for b in missing)
    if illegal:
        out.append("")
        out.append("ILLEGAL bins hit:")
        out.extend(f"  {b}: {n}" for b, n in sorted(illegal.items()))

    report = "\n".join(out)
    print(report)
    os.makedirs("cov", exist_ok=True)
    with open("cov/coverage_report.txt", "w") as f:
        f.write(report + "\n")

    sys.exit(0 if not missing and not illegal else 1)


if __name__ == "__main__":
    main(sys.argv[1:])
