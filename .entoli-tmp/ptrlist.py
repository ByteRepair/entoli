import subprocess,re,os
files=subprocess.check_output(['git','diff','master...HEAD','--name-only','--','*.md'],text=True).split()
def heads(p):
    hs=[]
    for l in open(p,encoding='utf-8'):
        m=re.match(r'^#{1,6}\s+(.*?)\s*$',l)
        if m: hs.append(m.group(1))
    return hs
# pattern: a `path.md` followed by a dash/paren and a list of quoted names before next path
pat=re.compile(r'`([A-Za-z0-9_./-]+\.md)`\s*(?:—|:|\()[^`]*?(?=(?:`[A-Za-z0-9_./-]+\.md`)|\Z)')
for f in files:
    raw=open(f,encoding='utf-8').read()
    flat=re.sub(r'\s+',' ',raw)
    # iterate path mentions, take up to next path mention (or 260 chars), grab quoted names
    ms=list(re.finditer(r'`([A-Za-z0-9_./-]+\.md)`',flat))
    for i,m in enumerate(ms):
        pth=m.group(1)
        end=ms[i+1].start() if i+1<len(ms) else min(len(flat),m.end()+300)
        seg=flat[m.end():min(end,m.end()+300)]
        names=re.findall(r'"([^"]{6,})"',seg)
        cands=[os.path.normpath(os.path.join(os.path.dirname(f),pth)),os.path.normpath(pth)]
        tgt=next((c for c in cands if os.path.isfile(c)),None)
        if not tgt or not names: continue
        hs=heads(tgt); txt=open(tgt,encoding='utf-8').read()
        for n in names:
            ok=any(n.lower()==h.lower() or n.lower() in h.lower() or h.lower() in n.lower() for h in hs) or n.lower() in txt.lower()
            if not ok:
                print(f"{f}: `{pth}` lists {n!r} — NOT a heading/text in target ({tgt})")
