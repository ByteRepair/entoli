import subprocess, re, os, sys, collections
STOP=set("the a an of to in and or is are was were be been for on at by with from that this it its as not no but if then so than into over under out up down we you they he she his her their our your my me them us there here what which who how when where all any each every some such only own same too very can will just should now".split())
def words(s): return [w for w in re.findall(r"[A-Za-z_][A-Za-z0-9_]*", s.lower()) if w not in STOP and len(w)>2]
def sent_split(text):
    text=re.sub(r'\n\s*[-*+]\s+','\n- ',text)
    out=[]
    for para in re.split(r'\n\s*\n',text):
        para=' '.join(para.split())
        if not para: continue
        for s in re.split(r'(?<=[.!?:;])\s+(?=[A-Z`*\d_"\'(\[])',para):
            if s.strip(): out.append(s.strip())
    return out
group=sys.argv[1]; master=sys.argv[2]
orig=subprocess.check_output(['git','show','master:'+master],text=True)
headsents=[]
for root,dirs,files in os.walk(group):
    for fn in sorted(files):
        if fn.endswith('.md'):
            p=os.path.join(root,fn)
            for s in sent_split(open(p,encoding='utf-8').read()):
                headsents.append((p,s,set(words(s))))
# whole-corpus token set for a second opinion
allcorp=set()
for _,_,ws in headsents: allcorp|=ws
cands=[]
for s in sent_split(orig):
    ws=set(words(s))
    if len(ws)<7: continue
    if ws <= allcorp and len(ws&allcorp)/len(ws) > 0.92:
        # tokens all appear somewhere, likely reworded or moved
        pass
    glob_cov=len(ws&allcorp)/len(ws)
    best=(0,None)
    for p,hs,hw in headsents:
        if not hw: continue
        c=len(ws&hw)/len(ws)
        if c>best[0]: best=(c,(p,hs))
    cands.append((glob_cov,best[0],best[1],s))
# report: sentences with low global token coverage OR low single-sentence containment
print("=== LOW GLOBAL TOKEN COVERAGE (<0.75) ===")
for g,b,bi,s in cands:
    if g<0.75:
        print(f"[glob={g:.2f} best={b:.2f}] {s[:500]}")
        print()
print("=== LOW BEST-SENTENCE CONTAINMENT (<0.55) BUT HIGH GLOBAL ===")
for g,b,bi,s in cands:
    if g>=0.75 and b<0.55:
        print(f"[glob={g:.2f} best={b:.2f}] {s[:400]}  <<<{bi[0] if bi else ''}>>>")
        print()
