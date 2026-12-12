# -*- coding: utf-8 -*-
# Consolidate the sweep CSVs into one table.
import glob, os, re

files = sorted(glob.glob(r"D:\llm\work\scan*.csv")) + [r"D:\llm\work\final_matrix.csv"]
rows = []
for fn in files:
    if not os.path.exists(fn):
        continue
    try:
        txt = open(fn, encoding="utf-8", errors="replace").read()
    except Exception:
        continue
    for line in txt.splitlines():
        parts = line.split("\t")
        if len(parts) < 3 or parts[1].startswith("ctx=") is False:
            continue
        if "decode=" not in parts[2]:
            continue
        tag = parts[0]
        dec = [float(m) for m in re.findall(r"decode=([0-9.]+)", parts[2])]
        pre = [float(m) for m in re.findall(r"prefill=([0-9.]+)", parts[2])]
        gen = re.findall(r"gen=([0-9]+)", parts[2])
        ctx = parts[1].replace("ctx=", "")
        gpu = parts[3].replace("GPU=", "").strip() if len(parts) > 3 else ""
        if dec:
            lo, hi = min(dec), max(dec)
            avg = sum(dec) / len(dec)
            rows.append((os.path.basename(fn), tag, ctx, len(dec), round(avg, 2), lo, hi,
                         round(sum(pre) / len(pre), 1) if pre else 0, gpu))

rows.sort(key=lambda r: -r[4])
print("%-16s %-26s %-9s %3s %7s %7s %7s %8s  %s" % ("file", "tag", "ctx", "n", "avg", "min", "max", "prefill", "gpu"))
for r in rows:
    print("%-16s %-26s %-9s %3d %7.2f %7.2f %7.2f %8.1f  %s" % r)
