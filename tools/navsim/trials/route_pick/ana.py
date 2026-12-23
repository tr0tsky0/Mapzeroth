import json,glob,sys,re
from collections import defaultdict
D=defaultdict(dict); meta={}
for f in glob.glob(sys.argv[1]):
    d=json.load(open(f)); key="gate%g r%g"%(d["spacing"],d["radius"]); meta[key]=d
    for r in d["rows"]: D[key][r["k"]]=r
pct=lambda v,p: sorted(v)[min(len(v)-1,int(p*len(v)))] if v else float("nan")
common=set.intersection(*[{k for k,r in x.items() if "free" in r and "roads" in r} for x in D.values()])
NP=int(sys.argv[2])
def best(key,k,m,n):
    v=[c[1] for c in D[key][k][m]["cand"][:n] if c[1]]
    return min(v) if v else None
for nm,ks in (("random",[k for k in common if k<NP]),("Barrens",[k for k in common if k>=NP])):
  for m in ("free","roads"):
    ref={k:min(b for b in [best(key,k,m,3) for key in D] if b) for k in ks}
    print("==",nm,m,len(ks),"walks; drawn price over the best found by any method")
    for key in sorted(D):
        for n in (1,2,3):
            v=[best(key,k,m,n)/ref[k] for k in ks if best(key,k,m,n)]
            infl=[D[key][k][m]["coarse"]/best(key,k,m,1) for k in ks if best(key,k,m,1)]
            print("  %-12s pick of %d: mean %.3f med %.3f p90 %.3f p95 %.3f max %.3f  >5%%: %d%%"%(key,n,sum(v)/len(v),pct(v,.5),pct(v,.9),pct(v,.95),max(v),100*sum(x>1.05 for x in v)/len(v)),"| estimate/real med %.2f p90 %.2f"%(pct(infl,.5),pct(infl,.9)) if n==1 else "")
for k in meta: print(k,"V",meta[k]["V"],"E",meta[k]["E"])
print("cap wrongly hit (roads > 1.5x free by estimate, not by the real lines) / asked")
for key in sorted(D):
    a=b=0
    for k in common:
        r=D[key][k]; e=r["roads"]["coarse"]>1.5*r["free"]["coarse"]; x=best(key,k,"roads",1); y=best(key,k,"free",1)
        t=x>1.5*y
        a+=e; b+= e and not t
    print("  ",key,b,"/",a,"of",len(common))
