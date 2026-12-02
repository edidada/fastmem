#!/usr/bin/env python3
"""把 bench_fastmem 的 CSV 输出与 bench/baseline.csv 对照。

设计原则：只防"数量级退化"。
  - 基线值取多台 runner 实测的下界再打 4 折，正常机器波动不会触发；
  - 某一项低于基线 → 判定退化，退出码 1；
  - 基线里没有的项 → 只提示，不失败（新增数据点先观察再收紧）。
"""

import sys
from collections import OrderedDict


def load_bench(path):
    rows = OrderedDict()
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            line = line.strip()
            if not line.startswith("BENCH,"):
                if line.startswith("#"):
                    print(line)
                continue
            parts = line.split(",")
            if len(parts) != 5:
                continue
            try:
                key = (parts[1], parts[2], int(parts[3]))
                val = float(parts[4])
            except ValueError:
                continue
            rows[key] = val
    return rows


def load_baseline(path):
    rows = {}
    try:
        fh = open(path, encoding="utf-8")
    except OSError:
        return rows
    with fh:
        for line in fh:
            line = line.strip()
            if not line or line.startswith("#") or line.startswith("func,"):
                continue
            parts = line.split(",")
            if len(parts) < 4:
                continue
            try:
                rows[(parts[0], parts[1], int(parts[2]))] = float(parts[3])
            except ValueError:
                continue
    return rows


def main():
    if len(sys.argv) != 3:
        print("用法: check_baseline.py <bench-out.csv> <baseline.csv>")
        return 2

    bench = load_bench(sys.argv[1])
    base = load_baseline(sys.argv[2])

    if not bench:
        print("没有解析到任何 BENCH 行，基准程序可能没跑起来")
        return 2

    print("\n| func | impl | size | 实测 MiB/s | 基线下限 | 结论 |")
    print("|---|---|---|---|---|---|")

    regressions = []
    unchecked = []

    if not base:
        print("| - | - | - | - | - | 无基线文件，仅记录本次数字 |")
        for key, val in bench.items():
            print("| %s | %s | %d | %.1f | - | 观察 |" % (key[0], key[1], key[2], val))
        print("\n基线为空，请把本次结果整理进 bench/baseline.csv")
        return 0

    for key, floor in base.items():
        if key not in bench:
            print("| %s | %s | %d | 缺失 | %.1f | 跳过（未覆盖） |"
                  % (key[0], key[1], key[2], floor))
            continue
        val = bench[key]
        ok = val >= floor
        print("| %s | %s | %d | %.1f | %.1f | %s |"
              % (key[0], key[1], key[2], val, floor, "OK" if ok else "退化"))
        if not ok:
            regressions.append((key, val, floor))

    for key in bench:
        if key not in base:
            unchecked.append(key)

    if unchecked:
        print("\n以下数据点还没有基线（不判定）：")
        for key in unchecked:
            print("  %s/%s/%d = %.1f MiB/s" % (key[0], key[1], key[2], bench[key]))

    if regressions:
        print("\n结论：发现 %d 项数量级退化" % len(regressions))
        for key, val, floor in regressions:
            print("  %s/%s/%d: %.1f < %.1f MiB/s" % (key[0], key[1], key[2], val, floor))
        return 1

    print("\n结论：全部不低于基线（共 %d 项）" % len(base))
    return 0


if __name__ == "__main__":
    sys.exit(main())
