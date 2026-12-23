import json
a,b=json.load(open("c60.json")),json.load(open("c40.json"))
p=lambda v,q:sorted(v)[int(q*(len(v)-1))]
for k in ("mb","mb_rough","mb_end"): print(k,round(a[k],1),round(b[k],1))
for m in ("fastest1","safest1"):
    R=[(x[m],y[m]) for x,y in zip(a["rows"],b["rows"])]
    print(m,"status",sum(x["status"]=="ok" for x,_ in R),sum(y["status"]=="ok" for _,y in R),"only one ok",[i for i,(x,y) in enumerate(R) if x["status"]!=y["status"]])
    R=[(x,y) for x,y in R if x["status"]==y["status"]=="ok"]
    for k in ("ms","search","draw","slice","settled","frames"):
        u,v=[x[k] for x,_ in R],[y[k] for _,y in R]
        print("  %-8s med %.0f -> %.0f  p95 %.0f -> %.0f  mean %.0f -> %.0f  max %.0f -> %.0f"%(k,p(u,.5),p(v,.5),p(u,.95),p(v,.95),sum(u)/len(u),sum(v)/len(v),max(u),max(v)))
    q=[y["yards"]/x["yards"] for x,y in R]
    print("  yards new/old total %.4f"%(sum(y["yards"] for _,y in R)/sum(x["yards"] for x,_ in R)),"min %.3f max %.3f"%(min(q),max(q)),"shorter>3%%: %d longer>3%%: %d"%(sum(z<.97 for z in q),sum(z>1.03 for z in q)))
W=lambda q:((2622.917-q[1])/101.33333,(1612.5-q[0])/67.5625)
def side(P):
    for u,v in zip(P,P[1:]):
        (x1,y1),(x2,y2)=W(u),W(v)
        if (y1-80.5)*(y2-80.5)<=0 and y1!=y2: return x1+(x2-x1)*(80.5-y1)/(y2-y1)
for k in a["rfd"]:
    print(k,*["%d yd %s"%(d["rfd"][k]["yards"],"WEST" if (side(d["rfd"][k]["pts"]) or 0)<45 else "road") for d in (a,b)])
