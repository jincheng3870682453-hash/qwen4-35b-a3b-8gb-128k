# -*- coding: utf-8 -*-
# Consolidate every sweep CSV into markdown tables for the report.
# PowerShell 5.1 Tee-Object writes UTF-16LE, so detect the BOM.
# The paired sweeps (scan16/scan17) use a different column layout, so the
# timing block is located by content instead of by a fixed column index.
import os, re

FILES = ["scan3.csv", "scan6.csv", "scan7.csv", "scan8.csv", "scan9.csv",
         "scan10.csv", "scan11.csv", "final_matrix2.csv",
         "scan12.csv", "scan13.csv", "scan14.csv", "scan15.csv",
         "scan16.csv", "scan17.csv"]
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
        ti = next((i for i, p in enumerate(parts) if "decode=" in p), None)
        if ti is None:
            continue
        timing = parts[ti]
        dec = [float(m) for m in re.findall(r"decode=([0-9.]+)", timing)]
        pre = [float(m) for m in re.findall(r"prefill=([0-9.]+)", timing)]
        gen = [int(m) for m in re.findall(r"gen=([0-9]+)", timing)]
        if not dec:
            continue
        tag = parts[1] if parts[0] == "ROUND" else parts[0]
        mctx = re.search(r"ctx=(\d+)", line)
        if mctx:
            ctx = mctx.group(1)
        else:
            mtag = re.search(r"(\d+)k", tag, re.I)
            ctx = str(int(mtag.group(1)) * 1024) if mtag else "?"
        gpu = ""
        for p in parts[ti + 1:]:
            if p.startswith("GPU=") or p.startswith("GPU["):
                gpu = p.replace("GPU=", "").replace("GPU[", "").replace("]", "").strip()
                break
        rows.append({"tag": tag, "ctx": ctx, "avg": sum(dec)/len(dec),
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
