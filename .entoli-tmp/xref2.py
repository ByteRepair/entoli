import subprocess,re,os
files=subprocess.check_output(['git','diff','master...HEAD','--name-only','--','*.md'],text=True).split()
quote=re.compile(r'"([^"]{8,})"')
md=re.compile(r'`([A-Za-z0-9_./-]+\.md)`')
def heads(p):
    hs=[]
    for l in open(p,encoding='utf-8'):
        m=re.match(r'^#{1,6}\s+(.*?)\s*$',l)
        if m: hs.append(m.group(1))
    return hs
seen=set()
for f in files:
    lines=open(f,encoding='utf-8').read().split('\n')
    offs=[0]
    for l in lines: offs.append(offs[-1]+len(l)+1)
    raw='\n'.join(lines)
    # paragraphs
    for para in re.finditer(r'(?:[^\n]|\n(?!\s*\n))+', raw):
        text=para.group(0)
        start=para.start()
        flat=re.sub(r'\s+',' ',text)
        qs=[(m.start(),m.group(1)) for m in quote.finditer(flat)]
        ms=[(m.start(),m.group(1)) for m in md.finditer(flat)]
        for qpos,q in qs:
            after=[ (p,path) for p,path in ms if p>qpos and p-qpos<130 ]
            if not after: continue
            path=after[0][1]
            cands=[os.path.normpath(os.path.join(os.path.dirname(f),path)),os.path.normpath(path)]
            tgt=next((c for c in cands if os.path.isfile(c)),None)
            if not tgt: continue
            hs=heads(tgt); txt=open(tgt,encoding='utf-8').read()
            if any(q.lower()==h.lower() for h in hs): continue
            if any(q.lower() in h.lower() or h.lower() in q.lower() for h in hs): continue
            if q.lower() in txt.lower(): 
                status="in-text-only"
            else:
                status="ABSENT"
            # find line number of quote in raw
            qfirst=q.split()[0]
            ln=None
            for idx,l in enumerate(lines):
                if qfirst in l: ln=idx+1; break
            key=(f,ln,q,path)
            if key in seen: continue
            seen.add(key)
            print(f"{status}: {f}:{ln}: {q!r} -> {tgt}")
