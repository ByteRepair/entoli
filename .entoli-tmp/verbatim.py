import subprocess,re,os,sys
group=sys.argv[1]; master=sys.argv[2]
def norm(t): return ' '.join(t.split())
orig=subprocess.check_output(['git','show','master:'+master],text=True)
head=[]
for root,d,fs in os.walk(group):
    for fn in sorted(fs):
        if fn.endswith('.md'):
            head.append((os.path.join(root,fn), norm(open(os.path.join(root,fn),encoding='utf-8').read())))
allhead=' ||| '.join(h[1] for h in head)
paras=[p.strip() for p in re.split(r'\n\s*\n',orig) if p.strip()]
miss=[]
tot=0; hit=0
for p in paras:
    n=norm(p)
    if len(n)<40: continue
    tot+=1
    if n in allhead: hit+=1
    else: miss.append(p)
print(f"paras {tot} verbatim {hit} missing {len(miss)}")
for p in miss:
    print("---")
    print(p[:1200])
