# -*- coding: utf-8 -*-
# Consolidate every sweep CSV into markdown tables for the report.
# PowerShell 5.1 Tee-Object writes UTF-16LE, so detect the BOM.
import os, re

FILES = ["scan3.csv", "scan6.csv", "scan7.csv", "scan8.csv", "scan9.csv",
         "scan10.csv", "scan11.csv", "final_matrix2.csv"]
BASE = r"D:\llm\work"

def read_text(path):
    raw = open(path, "rb").read()
    if raw[:2] in (b"\xff\xfe", b"\xfe\xff"):
        return raw.decode("utf-16", errors="replace")
    if raw[:3] == b"\xef\xbb\xbf":
        return raw[3:].decode("utf-8", errors="replace")
    return raw.decode("utf-8", errors="replace")

def parse(fn):
    path = os.path.join(BASE, fn)
    if not os.path.exists(path):
        return []
    rows = []
    for line in read_text(path).splitlines():
        parts = line.split("\t")
        if len(parts) < 3 or "decode=" not in parts[2]:
            continue
        dec = [float(m) for m in re.findall(r"decode=([0-9.]+)", parts[2])]
        pre = [float(m) for m in re.findall(r"prefill=([0-9.]+)", parts[2])]
        gen = [int(m) for m in re.findall(r"gen=([0-9]+)", parts[2])]
        ctx = parts[1].replace("ctx=", "")
        gpu = parts[3].replace("GPU=", "").strip() if len(parts) > 3 else ""
        if not dec:
            continue
        rows.append({"tag": parts[0], "ctx": ctx, "avg": sum(dec)/len(dec),
                     "lo": min(dec), "hi": max(dec), "n": len(dec),
                     "pre": sum(pre)/len(pre) if pre else 0.0,
                     "gen": max(gen) if gen else 0, "gpu": gpu})
    return rows

allrows = []
for fn in FILES:
    for r in parse(fn):
        r["src"] = fn.replace(".csv", "")
        allrows.append(r)

for src in FILES:
    src = src.replace(".csv", "")
    rs = [r for r in allrows if r["src"] == src]
    if not rs:
        continue
    print("### %s\n" % src)
    print("| config | ctx | rounds | gen len | prefill t/s | decode t/s | VRAM |")
    print("|---|---|---|---|---|---|---|")
    for r in rs:
        print("| %s | %s | %d | %d | %.0f | **%.1f** (%.1f-%.1f) | %s |" % (
            r["tag"], r["ctx"], r["n"], r["gen"], r["pre"], r["avg"], r["lo"], r["hi"], r["gpu"]))
    print("")

best = sorted(allrows, key=lambda r: -r["avg"])[:12]
print("### TOP 12 overall\n")
print("| config | ctx | decode t/s | VRAM |")
print("|---|---|---|---|")
for r in best:
    print("| %s | %s | **%.1f** (%.1f-%.1f) | %s |" % (r["tag"], r["ctx"], r["avg"], r["lo"], r["hi"], r["gpu"]))
