"""Local, content-addressed indexes for supported Studio text. Never import project code."""
import subprocess, ast, hashlib, json, posixpath, re, sys
from pathlib import PurePosixPath as Path
from pathlib import Path as Disk
manifest={'agents.md','claude.md','package.json','pyproject.toml','go.mod','composer.json','cargo.toml','package.swift','tsconfig.json'}
web_ext={'.php','.phtml','.css','.html','.htm','.js','.mjs','.jsx','.cjs'}
def web_files(source):
    return {p:v for p,v in source.items() if Path(p).suffix.lower() in web_ext}
def web_index(source):
    if not source:return {}
    here=Disk(__file__).resolve().parent
    exe=here.parent/'MacOS'/'studio-index' if here.name=='Resources' else here.parent/'build/parsers/MacOS/studio-index'
    proc=subprocess.run([str(exe)],input=json.dumps(source).encode(),capture_output=True,
        timeout=18,check=True,cwd='/',env={'PATH':'/usr/bin:/bin','HOME':'/var/empty'})
    result=json.loads(proc.stdout)
    if result.keys()!=source.keys():raise ValueError('Incomplete web index')
    return result
def scan(path,text):
    symbols=[];imports=[]
    if path.endswith('.py'):
        try:
            root=ast.parse(text)
            for n in ast.walk(root):
                if isinstance(n,ast.Import):imports.extend(a.name.replace('.','/') for a in n.names)
                if isinstance(n,ast.ImportFrom):
                    prefix='../'*(n.level-1)+'./' if n.level else ''
                    module=prefix+(n.module or '').replace('.','/')
                    imports.extend([module]+[module.rstrip('/')+'/'+a.name for a in n.names])
                if isinstance(n,(ast.FunctionDef,ast.AsyncFunctionDef,ast.ClassDef)):
                    symbols.append(str(n.lineno)+' '+text.splitlines()[n.lineno-1].strip()[:136])
            return symbols,imports,'AST'
        except (SyntaxError,ValueError,RecursionError):return [],[],'invalid Python'
    for i,line in enumerate(text.splitlines()):
        m=re.match(r'^\s*(?:(?:public|private|static|abstract|export|final|default|async|open|internal|pub)\s+)*(?:class|interface|func|function|struct|type|enum|trait|protocol|fn|const|def|let)\s+',line)
        if m:symbols.append(str(i+1)+' '+line.strip()[:136])
        imports.extend(re.findall(r'''(?:from\s+|import\s+|require\(\s*|#include\s*)['"]([^'"]+)['"]''',line))
    return symbols,imports,'symbols'
def index(data):
    source=data['source'];old=data.get('previous',{});out={};tokens=set(re.findall('[a-zA-Z0-9_]{3,}',data['goal'].lower()))
    digests={p:hashlib.sha256(t.encode()).hexdigest() for p,t in source.items()}
    web=web_files(source)
    updates=web_index({p:t for p,t in web.items() if old.get(p,{}).get('digest')!=digests[p] or 'errors' not in old.get(p,{})})
    for path,text in source.items():
        k=digests[path]
        before=old.get(path,{})
        if path in updates:info=dict(digest=k,**updates[path])
        elif before.get('digest')==k:info=dict(before)
        else:
            defs,refs,kind=scan(path,text)
            info=dict(digest=k,symbols=defs[:100],imports=refs[:120],kind=kind)
        out[path]=info
    classes={}
    for p,row in out.items():
        if row['kind']=='PHP AST':
            for symbol in row['symbols']:
                parts=symbol.split(' ',2)
                if len(parts)==3 and parts[1] in {'class','trait','interface','enum'}:
                    classes[parts[2].replace('\\','/').lower()]=p
    for path,info in out.items():
        deps=set()
        for ref in info['imports']:
            if not ref:continue
            if info['kind']=='PHP AST' and ref.strip('/').lower() in classes:
                deps.add(classes[ref.strip('/').lower()]);continue
            roots=[''] if ref.startswith('/') else [posixpath.dirname(path),'','src']
            for root in roots:
                name=posixpath.normpath(posixpath.join(root,ref.lstrip("/")))
                for ext in ('','.py','/__init__.py','.ts','.js','.tsx','.jsx','.mjs','.cjs','.php','.css','.html','/index.ts','/index.js','/index.mjs'):
                    if name+ext in source:deps.add(name+ext);break
                else:continue
                break
        info['deps']=sorted(deps-{path})
    def weight(path):
        words=set(re.findall('[a-zA-Z0-9_]{3,}',(path+' '+' '.join(out[path]['symbols'])).lower()))
        return (-len(tokens & words),path)
    rows=[];size=0
    for p in sorted(out,key=weight):
        r=out[p];line=p+' ['+r['kind']+'] '+' '.join(r.get('errors',[])[:1])+' '+', '.join(r['symbols'][:9])+' -> '+', '.join(r['deps'][:8])
        if size+len(line.encode())>47000:continue
        size+=len(line.encode());rows.append(line)
    rules={p:t[:2500] for p,t in source.items() if Path(p).name.lower() in manifest}
    requested=data.get('paths',[])
    selected=[];budget=88000
    def add(p):
        nonlocal budget
        if p not in source or p in selected:return
        if len(source[p].encode())<=budget:
            selected.append(p);budget-=len(source[p].encode())
    for p in requested:add(p)
    for p in requested:
        for other in out.get(p,{}).get('deps',[]):add(other)
    for p in sorted(out,key=weight):
        if set(requested).intersection(out[p]['deps']):add(p)
    return dict(entries=out,overview='\n'.join(rows),rules=dict(sorted(rules.items())[:8]),context={p:source[p] for p in selected})
if __name__=='__main__':
    print(json.dumps(index(json.loads(Disk(sys.argv[1]).read_text()))))
