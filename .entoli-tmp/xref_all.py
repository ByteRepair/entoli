import subprocess,re,os
pat=re.compile(r'"([^"]+)"\s+in\s+`([^`]+)`')
files=[]
for root,d,fs in os.walk('.'):
    if '/.git' in root or '.entoli-tmp' in root: continue
    for f in fs:
        if f.endswith('.md'): files.append(os.path.join(root,f).lstrip('./'))
def heads(p):
    out=[]
    try: txt=open(p,encoding='utf-8').read()
    except: return out,txt
    for l in txt.split('\n'):
        m=re.match(r'^#{1,6}\s+(.*?)\s*$',l)
        if m: out.append(m.group(1))
    return out,txt
def resolves(f,sec,pth,heads_func):
    cands=[os.path.normpath(os.path.join(os.path.dirname(f),pth)),os.path.normpath(pth)]
    tgt=next((c for c in cands if os.path.isfile(c)),None)
    if not tgt: return 'nofile',None
    hs,txt=heads_func(tgt)
    if any(sec.lower()==h.lower() or sec.lower() in h.lower() or h.lower() in sec.lower() for h in hs): return 'ok',tgt
    if sec.lower() in txt.lower(): return 'intext',tgt
    return 'absent',tgt
def master_text(p):
    r=subprocess.run(['git','show','master:'+p],capture_output=True,text=True)
    return r.stdout if r.returncode==0 else None
def master_heads(p):
    t=master_text(p)
    if t is None: return [],[]
    out=[]
    for l in t.split('\n'):
        m=re.match(r'^#{1,6}\s+(.*?)\s*$',l)
        if m: out.append(m.group(1))
    return out,t
for f in files:
    raw=open(f,encoding='utf-8').read()
    lines=raw.split('\n'); offs=[0]
    for l in lines: offs.append(offs[-1]+len(l)+1)
    flat=''; mapping=[]
    for idx,l in enumerate(lines):
        if flat: flat+=' '
        mapping.append((len(flat),idx+1)); flat+=l.strip()
    for m in pat.finditer(flat):
        pos=m.start(); line=max(ln for o,ln in mapping if o<=pos)
        sec,pth=m.group(1),m.group(2)
        st,tgt=resolves(f,sec,pth,heads)
        if st in ('ok',): continue
        # was it ok in master?
        cands=[os.path.normpath(os.path.join(os.path.dirname(f),pth)),os.path.normpath(pth)]
        mtgt=next((c for c in cands if master_text(c) is not None),None)
        mst='-'
        if mtgt:
            mst,_=resolves(f,sec,pth,master_heads)
        if mst=='ok' or mst=='intext':
            print(f"REGRESSION ({st}): {f}:{line}: {sec!r} in {pth}")
        else:
            print(f"pre-existing ({st}, master {mst}): {f}:{line}: {sec!r} in {pth}")
