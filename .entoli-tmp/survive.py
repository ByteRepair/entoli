import subprocess, re, os, sys, json
STOP=set("the a an of to in and or is are was were be been for on at by with from that this it its as not no but if then so than into over under out up down we you they he she his her their our your my me them us".split())
def toks(s):
    return [w for w in re.findall(r"[A-Za-z_][A-Za-z0-9_]*", s.lower()) if w not in STOP and len(w)>2]
def paras(text):
    text=re.sub(r'```.*?```','',text,flags=re.S)
    parts=re.split(r'\n\s*\n', text)
    out=[]
    for p in parts:
        p=p.strip()
        if not p: continue
        out.append(p)
    return out
def load(p):
    return open(p, encoding='utf-8').read()
group=sys.argv[1]; master=sys.argv[2]
orig=subprocess.check_output(['git','show','master:'+master],text=True)
headparas=[]
for root,dirs,files in os.walk(group):
    for fn in files:
        if fn.endswith('.md'):
            p=os.path.join(root,fn)
            for i,par in enumerate(paras(load(p))):
                headparas.append((p,par,set(toks(par))))
cands=[]
for i,par in enumerate(paras(orig)):
    ot=set(toks(par))
    if len(ot)<6: continue
    best=0; bestinfo=None
    for p,hp,ht in headparas:
        if not ht: continue
        # coverage: fraction of original tokens present
        cov=len(ot & ht)/len(ot)
        # also jaccard
        if cov>best:
            best=cov; bestinfo=(p,hp)
    if best<0.72:
        cands.append((best,i,par,bestinfo))
cands.sort()
for best,i,par,bi in cands:
    print(f"### cov={best:.2f} masterpara#{i}  best={bi[0] if bi else None}")
    print(par[:900].replace('\n',' | '))
    print()
