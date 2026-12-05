import struct, sys, collections, os
def rd(f,n): return f.read(n)
def rstr(f):
    n=struct.unpack("<Q",rd(f,8))[0]; return rd(f,n).decode("utf-8","replace")
def rval(f,t):
    if t==0: return struct.unpack("<b",rd(f,1))[0]
    if t==1: return struct.unpack("<B",rd(f,1))[0]
    if t==2: return struct.unpack("<h",rd(f,2))[0]
    if t==3: return struct.unpack("<H",rd(f,2))[0]
    if t==4: return struct.unpack("<i",rd(f,4))[0]
    if t==5: return struct.unpack("<I",rd(f,4))[0]
    if t==6: return struct.unpack("<f",rd(f,4))[0]
    if t==7: return struct.unpack("<?",rd(f,1))[0]
    if t==8: return rstr(f)
    if t==9:
        et=struct.unpack("<I",rd(f,4))[0]; ln=struct.unpack("<Q",rd(f,8))[0]
        return [rval(f,et) for _ in range(ln)]
    if t==10: return struct.unpack("<Q",rd(f,8))[0]
    if t==11: return struct.unpack("<q",rd(f,8))[0]
    if t==12: return struct.unpack("<d",rd(f,8))[0]
    raise ValueError(t)
TY={0:"F32",1:"F16",2:"Q4_0",3:"Q4_1",6:"Q5_0",7:"Q5_1",8:"Q8_0",9:"Q8_1",10:"Q2_K",11:"Q3_K",
    12:"Q4_K",13:"Q5_K",14:"Q6_K",15:"Q8_K",16:"IQ2_XXS",17:"IQ2_XS",18:"IQ3_XXS",19:"IQ1_S",
    20:"IQ4_NL",21:"IQ3_S",22:"IQ2_S",23:"IQ4_XS",24:"Q4_0_4_4",25:"Q4_0_4_8",26:"Q4_0_8_8",
    29:"IQ1_M",30:"BF16",34:"TQ1_0",35:"TQ2_0"}
path=sys.argv[1]; fsize=os.path.getsize(path)
with open(path,"rb") as f:
    rd(f,4); ver=struct.unpack("<I",rd(f,4))[0]
    nt=struct.unpack("<Q",rd(f,8))[0]; nkv=struct.unpack("<Q",rd(f,8))[0]
    kv={}
    for i in range(nkv):
        k=rstr(f); t=struct.unpack("<I",rd(f,4))[0]; kv[k]=rval(f,t)
    tens=[]
    for i in range(nt):
        nm=rstr(f); nd=struct.unpack("<I",rd(f,4))[0]
        dims=[struct.unpack("<Q",rd(f,8))[0] for _ in range(nd)]
        tt=struct.unpack("<I",rd(f,4))[0]; off=struct.unpack("<Q",rd(f,8))[0]
        tens.append([nm,dims,tt,off,0])
tens.sort(key=lambda x:x[3])
for i in range(len(tens)-1): tens[i][4]=tens[i+1][3]-tens[i][3]
if tens: tens[-1][4]=fsize-tens[-1][3]
print("FILE %s  %.3f GiB  tensors=%d" % (os.path.basename(path), fsize/2**30, nt))
if nt<=5:
    for nm,dims,tt,off,sz in tens:
        print("   TENSOR %-40s dims=%s type=%s size=%.3f GiB" % (nm, dims, TY.get(tt,"T%d"%tt), sz/2**30))
    print()
    raise SystemExit(0)
n_ex=kv.get("qwen4exp.expert_count") or kv.get("expert_count") or 0
n_use=kv.get("qwen4exp.expert_used_count") or kv.get("expert_used_count") or 0
total=0;active=0;nonl=0
moe=collections.defaultdict(int);att=collections.defaultdict(int);tb=collections.Counter();tc=collections.Counter()
for nm,dims,tt,off,sz in tens:
    total+=sz; tn=TY.get(tt,"T%d"%tt); tb[tn]+=sz; tc[tn]+=1
    p=nm.split(".")
    if p[0]=="blk" and len(p)>1:
        try: il=int(p[1])
        except ValueError: continue
        if len(p)>=3 and p[2] in ("ffn_gate_exps","ffn_up_exps","ffn_down_exps"):
            moe[il]+=sz
            if n_ex: active+=sz//n_ex*n_use
            continue
        att[il]+=sz; active+=sz
    else:
        nonl+=sz
moe_avg=sum(moe.values())/max(len(moe),1); att_avg=sum(att.values())/max(len(att),1)
print("  layers_with_moe=%d  moe_avg=%.1f MiB  attn_avg=%.1f MiB" % (len(moe), moe_avg/2**20, att_avg/2**20))
print("  ACTIVE/token = %.1f MiB (%.3f GB)  | ceiling 29GB/s=%.1f t/s  200GB/s=%.1f t/s" % (
    active/2**20, active/1e9, 29e9/max(active,1), 200e9/max(active,1)))
print("  top types: " + ", ".join("%s %.2fGiB"%(t,b/2**30) for t,b in tb.most_common(6)))
print()
