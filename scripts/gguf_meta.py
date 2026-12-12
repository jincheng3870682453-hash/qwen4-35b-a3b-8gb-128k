# -*- coding: utf-8 -*-
import struct, sys, collections
path = sys.argv[1]
f = open(path, "rb")
def rd(fmt):
    n = struct.calcsize(fmt); return struct.unpack(fmt, f.read(n))
def rstr():
    n, = rd("<Q"); return f.read(n).decode("utf-8", "replace")
magic, version, n_tensors, n_kv = rd("<IIQQ")
FMT = {0:"B",1:"b",2:"H",3:"h",4:"I",5:"i",6:"f",10:"Q",11:"q",12:"d"}
def rval(t):
    if t == 8: return rstr()
    if t == 9:
        et, ln = rd("<IQ"); return [rval(et) for _ in range(ln)]
    if t == 7: return rd("<?")[0]
    if t in FMT: return rd("<" + FMT[t])[0]
    raise RuntimeError("bad type %d" % t)
for _ in range(n_kv):
    k = rstr(); t, = rd("<I"); rval(t)
names = []
for _ in range(n_tensors):
    nm = rstr(); nd, = rd("<I"); dims = rd("<" + "Q" * nd); tt, = rd("<I"); off, = rd("<Q")
    names.append((nm, dims))
heads = collections.Counter(nm.split(".")[0] for nm, _ in names)
print("--- tensor heads ---")
for k, v in heads.most_common(30): print("%-22s %d" % (k, v))
for tag in ("nextn", "mtp", "ple"):
    sel = [(nm, d) for nm, d in names if tag in nm.lower()]
    print("--- %s : %d ---" % (tag, len(sel)))
    for nm, d in sel[:30]: print("   %s  dims=%s" % (nm, list(d)))
print("--- first 8 tensors ---")
for nm, d in names[:8]: print("   %s dims=%s" % (nm, list(d)))
f.close()
