# writes valid DTS core frames with everything chosen at random (or fixed), to compare decoders
import os,random,re,sys
# the code books, from the app's own table file
H=open(os.path.join(os.path.dirname(os.path.abspath(__file__)),"../../Core/Sources/MkvHLS/dtstables.h")).read()
def nums(name): return [int(x) for x in re.findall(r"-?\d+",re.search(re.escape(name)+r"(?:\[\w*\])+ = \{(.*?)\};",H,re.S).group(1).split("*/")[-1])]
at=nums("book_at"); code=nums("book_code"); val=nums("book_value"); J=dict(sl=nums("step_lossy"),r6=nums("rms6"),r7=nums("rms7")); T={}
first={k.lower():int(v) for k,v in re.findall(r"BOOK_(\w+) = (\d+)",H)}; ends=sorted(first.values())+[len(at)//2]
for k,v in first.items(): T[k]=[[(val[i],code[i]>>16,code[i]&65535) for i in range(at[2*b],at[2*b]+at[2*b+1])] for b in range(v,ends[ends.index(v)+1])]
LEV=[1,3,5,7,9,13,17,25]; BB=[0,7,10,12,13,15,17,19]; QN=["q3","q5","q7","q9","q13","q17","q25","q33","q65","q129"]; CHO=[1,3,3,3,3,7,7,7,7,7]
enc={k:[{v:(l,c) for v,l,c in t} for t in ts] for k,ts in T.items()}
class W:
    def __init__(s): s.b=[]
    def put(s,v,n): s.b.append(format(v&((1<<n)-1),"0%db"%n)) if n else None
    def sym(s,k,t,v): l,c=enc[k][t][v]; s.put(c,l)
NCH=[1,2,2,2,2,3,3,4,4,5]
AMP=[1.0]
def frame(R,mode,lfe,rows,filts=0,hist=1,pred=.3,vq=True,jointp=.3,big=0,aspf=None,crc=None,rate=15,sumd=True,books=True,fixed=None,sfix=None,amp=1.0):
    AMP[0]=amp
    n=NCH[mode]; w=W(); aspf=R.random()<.3 if aspf is None else aspf; crc=R.random()<.3 if crc is None else crc
    drc=R.random()<.3; front=int(sumd and mode in(2,5,8,9) and R.random()<.3); rear=int(sumd and mode in(8,9) and R.random()<.3)
    
    if sfix: front,rear=sfix
    w.put(0x7FFE8001,32); w.put(1,1); w.put(31,5); w.put(crc,1); w.put(rows-1,7); at=len(w.b); w.put(0,14); w.put(mode,6); w.put(13,4); w.put(rate,5); w.put(0,1); w.put(drc,1); w.put(0,1+1+1+3+1); w.put(aspf,1); w.put(lfe,2); w.put(hist,1)
    if crc: w.put(0,16)
    w.put(filts,1); w.put(7,4); w.put(0,2+3); w.put(front,1); w.put(rear,1); w.put(0,4)
    eights=rows//8; parts=[]
    while eights: e=min(eights,R.randint(1,4)); parts.append(e); eights-=e
    if len(parts)>16: parts=[4]*(rows//32)
    w.put(len(parts)-1,4); w.put(n-1,3)
    bands=[R.randint(4,32) for _ in range(n)]; coded=[R.randint(max(1,b-6),b) if vq else b for b in bands]
    joint=[0]*n
    if n>1 and R.random()<jointp:
        c=R.randrange(1,n); joint[c]=1; bands[c]=R.randint(4,20); coded[c]=min(coded[c],bands[c]); bands[0]=max(bands[0],bands[c]+3); coded[0]=bands[0]
    for b in bands: w.put(b-2,5)
    for c in coded: w.put(c-1,5)
    for j in joint: w.put(j,3)
    tb=[R.randrange(4) for _ in bands]; sb=[R.randrange(7) for _ in bands]; bb=[R.randrange(7) for _ in bands]
    for x in tb: w.put(x,2)
    for x in sb: w.put(x,3)
    for x in bb: w.put(x,3)
    bk=[[R.randint(0,CHO[i]) for i in range(10)] for _ in bands]
    for i in range(10):
        for c in range(n): w.put(bk[c][i],1 if i==0 else 2 if i<5 else 3)
    adj=[1,1.125,1.25,1.4375]
    for i in range(10):
        for c in range(n):
            if bk[c][i]<CHO[i]: w.put(R.randrange(4),2)
    if crc: w.put(0,16)
    for ss in parts:
        w.put(ss-1,2); w.put(0,3)
        pm=[[int(R.random()<pred) for _ in range(b)] for b in bands]
        for c in range(n):
            for k in range(bands[c]): w.put(pm[c][k],1)
        for c in range(n):
            for k in range(bands[c]):
                if pm[c][k]: w.put(R.randrange(4096) if fixed is None else fixed,12)
        ab=[]
        for c in range(n):
            a=[]
            for k in range(coded[c]):
                v=R.choice([0,1,2,3,4,5,6,7,8,9,10,11,12]+([13,14,15,18,22,26] if R.random()<.2 else []))
                if bb[c]<5: v=min(max(v,1),12); w.sym("abits",bb[c],v)
                else:
                    v=min(v,15 if bb[c]==5 else 26); w.put(v,4 if bb[c]==5 else 5)
                a.append(v)
            ab.append(a)
        tm=[[0]*coded[c] for c in range(n)]
        if ss>1:
            for c in range(n):
                for k in range(coded[c]):
                    if ab[c][k]: tm[c][k]=R.choice([0,0,0,1,2,3]) ; tm[c][k]=min(tm[c][k],3); w.sym("tmode",tb[c],tm[c][k])
        for c in range(n):
            cur=0; tab=J["r7"] if sb[c]==6 else J["r6"]
            def one(step):
                global_=None
                want=AMP[0]*R.uniform(200,30000)/max(step,1e-9) if step else AMP[0]*R.uniform(200,30000)
                idx=min(range(125 if sb[c]==6 else 63),key=lambda i:abs(tab[i]-want))
                return idx
            for k in range(bands[c]):
                if k<coded[c] and not ab[c][k]: continue
                st=(J["sl"][ab[c][k]]/4194304*(LEV[ab[c][k]] if ab[c][k]<8 else 2**(ab[c][k]-3))/2) if k<coded[c] else 4
                for _ in range(1+(k<coded[c] and tm[c][k]>0)):
                    i=one(st)
                    if sb[c]<5:
                        dlt=max(-64,min(64,i-cur)); 
                        cur+=dlt; w.sym("scales",sb[c],dlt)
                    else: w.put(i,6 if sb[c]==5 else 7)
        jb=[R.randrange(7) if j else 0 for j in joint]
        for c in range(n):
            if joint[c]: w.put(jb[c],3)
        for c in range(n):
            if joint[c]:
                for k in range(bands[c],bands[joint[c]-1]):
                    v=R.randint(-30,10)
                    if jb[c]<5: w.sym("scales",jb[c],v)
                    else: w.put(max(v,0),6 if jb[c]==5 else 7)
        if drc: w.put(0,8)
        if crc: w.put(0,16)
        for c in range(n):
            for k in range(coded[c],bands[c]): w.put(R.randrange(1024),10)
        if lfe:
            for _ in range(2*lfe*ss): w.put(R.randint(-100,100),8)
            w.put(R.randint(60,85),8)
        for e in range(ss):
            for c in range(n):
                for k in range(coded[c]):
                    a=ab[c][k]
                    if not a: continue
                    if a<=10 and bk[c][a-1]<CHO[a-1]:
                        L=[3,5,7,9,13,17,25,33,65,129][a-1]
                        for _ in range(8): w.sym(QN[a-1],bk[c][a-1],R.randint(-(L//2),L//2))
                    elif a<=7:
                        for _ in range(2):
                            v=0
                            for j in range(4): v=v*LEV[a]+R.randrange(LEV[a])
                            w.put(v,BB[a])
                    else:
                        for _ in range(8): m=2**(a-4)-1; w.put(R.randint(-m,m),a-3)
            if e==ss-1 or aspf: w.put(0xFFFF,16)
    s="".join(w.b); s+="0"*(-len(s)%32); size=len(s)//8
    if size<96: s+="0"*(8*(96-size)); size=96
    pre=len("".join(w.b[:at])); s=s[:pre]+format(size-1,"014b")+s[pre+14:]
    return int(s,2).to_bytes(size,"big") if size<=16384 else None
def stream(seed,frames=12,**k):
    R=random.Random(seed); m=k.pop("mode",R.randrange(10)); l=k.pop("lfe",R.randrange(3)); rows=k.pop("rows",R.choice([16,32,64,16])); f=k.pop("filts",R.randrange(2)); o=b""
    while frames:
        x=frame(R,m,l,rows,filts=f,hist=int(R.random()<k.get('hp',.8)),**{a:b for a,b in k.items() if a!='hp'})
        if x: o+=x; frames-=1
    return o,(m,l,rows,f)
if __name__=="__main__":
    a,b=int(sys.argv[1]),int(sys.argv[2])
    for s in range(a,b):
        d,i=stream(s,40,amp=.05,sfix=(s%2,s%2) if s%10 in(2,8,9) else None,sumd=False,pred=.5,mode=s%10,hp=.5); open(sys.argv[3]+"/s%03d_m%d_l%d_r%d_f%d.dts"%((s,)+i),"wb").write(d)
