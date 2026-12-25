import sys, os, re, yaml
files=[]; args=sys.argv[1:]
i=0
while i < len(args):
    if args[i]=='-f': files.append(args[i+1]); i+=2
    elif args[i]=='--project-name': i+=2
    else: i+=1
def interp(text, env):
    def repl(m):
        name=m.group(1); op=m.group(2) or ''; arg=m.group(3) or ''
        v=env.get(name)
        if op in (':-','-'):
            return v if v not in (None,'') else arg
        return v or ''
    return re.sub(r'\$\{([A-Za-z_][A-Za-z0-9_]*)(?:(:?-)([^}]*))?\}', repl, text)
env=dict(os.environ)
def deep(a, b):
    if isinstance(a, dict) and isinstance(b, dict):
        out = dict(a)
        for k, v in b.items():
            out[k] = deep(out[k], v) if k in out else v
        return out
    if isinstance(a, list) and isinstance(b, list):
        return a + b
    return b
merged={}
for f in files:
    doc=yaml.safe_load(interp(open(f).read(), env)) or {}
    merged=deep(merged, doc)
base=os.path.dirname(os.path.abspath(files[0]))
for sname,svc in (merged.get('services') or {}).items():
    b=svc.get('build')
    if isinstance(b,str): b=svc['build']={'context':b}
    if isinstance(b,dict):
        if 'context' in b: b['context']=os.path.normpath(os.path.join(base,b['context']) if not os.path.isabs(b['context']) else b['context'])
        if 'dockerfile' in b and not os.path.isabs(b['dockerfile']):
            b['dockerfile']=os.path.normpath(os.path.join(b.get('context',base),b['dockerfile']))
    vols=[]
    for v in svc.get('volumes') or []:
        if isinstance(v,str):
            parts=v.split(':'); src=parts[0]
            if src.startswith(('.','/','~')):
                src=os.path.expanduser(src)
                if not os.path.isabs(src): src=os.path.normpath(os.path.join(base,src))
                parts[0]=src; v=':'.join(parts)
        vols.append(v)
    if vols: svc['volumes']=vols
print(yaml.safe_dump(merged, sort_keys=False))
