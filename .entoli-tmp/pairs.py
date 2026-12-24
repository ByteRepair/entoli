import subprocess,re,os,sys
STOP=set("the a an of to in and or is are was were be been for on at by with from that this it its as not no but if then so than into over under out up down we you they he she his her their our your my me them us there here what which who how when where all any each every some such only own same too very can will just should now".split())
def words(s): return set(w for w in re.findall(r"[A-Za-z_][A-Za-z0-9_]*", s.lower()) if w not in STOP and len(w)>2)
def norm(t): return ' '.join(t.split())
def paras(text):
    return [p.strip() for p in re.split(r'\n\s*\n', text) if p.strip()]
group=sys.argv[1]; master=sys.argv[2]
orig=subprocess.check_output(['git','show','master:'+master],text=True)
heads=[]
for root,d,fs in os.walk(group):
    for fn in sorted(fs):
        if fn.endswith('.md'):
            p=os.path.join(root,fn)
            for i,par in enumerate(paras(open(p,encoding='utf-8').read())):
                heads.append((p,i+1,norm(par),words(par)))
allhead=' '.join(h[2] for h in heads)
miss=[p for p in paras(orig) if len(norm(p))>=40 and norm(p) not in allhead]
for m in miss:
    mw=words(m)
    scored=[]
    for p,i,t,hw in heads:
        if not hw: continue
        cov=len(mw&hw)/len(mw) if mw else 0
        scored.append((cov,p,i,t))
    scored.sort(reverse=True)
    print("="*70)
    print("MASTER:")
    print(norm(m)[:1600])
    for cov,p,i,t in scored[:2]:
        print(f"--- HEAD candidate cov={cov:.2f} {p}:{i}")
        print(t[:1600])
    print()
