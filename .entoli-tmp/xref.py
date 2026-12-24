import subprocess,re,os,sys
files=subprocess.check_output(['git','diff','master...HEAD','--name-only','--','*.md'],text=True).split()
pat=re.compile(r'"([^"]+)"\s+in\s+`([^`]+)`')
def headings(p):
    out=[]
    for l in open(p,encoding='utf-8'):
        m=re.match(r'^#{1,6}\s+(.*?)\s*$',l)
        if m: out.append(m.group(1))
    return out
bad=0
for f in files:
    raw=open(f,encoding='utf-8').read()
    # build mapping of offset->line
    lines=raw.split('\n')
    offs=[0]
    for l in lines: offs.append(offs[-1]+len(l)+1)
    flat=''
    mapping=[]
    for idx,l in enumerate(lines):
        s=l.strip()
        if flat: flat+=' '
        mapping.append((len(flat),idx+1))
        flat+=s
    for m in pat.finditer(flat):
        pos=m.start()
        line=max(ln for o,ln in mapping if o<=pos) if mapping else 1
        sec,pth=m.group(1),m.group(2)
        cands=[os.path.normpath(os.path.join(os.path.dirname(f),pth)),os.path.normpath(pth)]
        found=None
        for c in cands:
            if os.path.isfile(c): found=c;break
        if not found:
            print(f"MISSING FILE: {f}:{line}: {sec!r} in {pth!r}"); bad+=1; continue
        hs=headings(found)
        if any(sec.lower()==h.lower() for h in hs): continue
        if any(sec.lower() in h.lower() or h.lower() in sec.lower() for h in hs): continue
        # pointer: does any line in target mention section name?
        txt=open(found,encoding='utf-8').read().lower()
        ptr = sec.lower() in txt
        print(f"NO HEADING: {f}:{line}: {sec!r} in {found} (name appears in file: {ptr})"); bad+=1
print("checked; issues:",bad)
