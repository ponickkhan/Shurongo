"""Git data for one disposable Studio task. No implicit staging or network access."""
import os,sys,json,subprocess,hashlib,re,tempfile,runpy
from pathlib import Path
args=json.loads(Path(sys.argv[1]).read_text())
action=args['action'];path=args.get('path','');value=args.get('value','')
def require(test,message):
    if not test:raise ValueError(message)
def git(*params,ok=(0,),raw=None,env=None):
    cmd=[os.environ['STUDIO_GIT'],'--no-optional-locks','-c','core.fsmonitor=false','-c','core.hooksPath=/dev/null','-c','user.name=Shurongo Studio','-c','user.email=studio@example.invalid','-c','protocol.ext.allow=never','-c','credential.interactive=false',*params]
    p=subprocess.run(cmd,input=raw,timeout=40,env=env or dict(os.environ,GIT_TERMINAL_PROMPT='0',GIT_EDITOR='true'),capture_output=True)
    if p.returncode not in ok:raise ValueError(p.stderr.decode(errors='replace')[:380] or "Git did not complete. Inspect the working tree.")
    return p.stdout
def text(*params):return git(*params).decode('utf8','replace').strip()
def state():
    data=git('status','--porcelain=v1','-z','--no-renames','-uall')
    changes={os.fsdecode(entry[3:]):entry[:2].decode() for entry in data.split(b'\0') if entry}
    dirs={key:Path(text('rev-parse','--git-path',key)).exists() for key in ['MERGE_HEAD','CHERRY_PICK_HEAD','rebase-merge','rebase-apply']}
    operation='rebase' if dirs['rebase-merge'] or dirs['rebase-apply'] else 'cherry-pick' if dirs['CHERRY_PICK_HEAD'] else 'merge' if dirs['MERGE_HEAD'] else ''
    return dict(changes=changes,branch=text('branch','--show-current'),head=text('rev-parse','HEAD'),branches=text('branch','--format=%(refname:short)').splitlines(),history=text('log','-35','--format=%H %s').splitlines(),stashes=text('stash','list','--format=%gd %s').splitlines(),operation=operation,remote='origin' in text('remote').splitlines())
def details():
    cached=args.get('staged',False)
    flag=['--cached'] if cached else []
    if args.get('commit'):
        key=args['commit'];require(re.fullmatch('[a-f0-9]{40}',key),'Invalid commit')
        diff=git('show','--no-ext-diff','--no-textconv','--format=medium',key)
    elif path:
        require(not Path(path).is_absolute() and not any(i in ('','.','..','.git') for i in path.split('/')),'Choose a Git file')
        flags=['--no-ext-diff','--no-textconv','--no-color','--no-renames','--full-index']
        diff=git('diff',*flag,*flags,'--',':(literal)'+path)
        if not diff and not cached and git('ls-files','-o','--exclude-standard','--',':(literal)'+path):
            require(not Path(path).is_symlink() and Path(path).is_file(),'Links cannot be previewed')
            diff=git('diff','--no-index',*flags,'--','/dev/null',path,ok=(0,1))
    else:diff=git('diff','--cached','--stat','--no-ext-diff','--no-textconv')
    digest=hashlib.sha256(diff).hexdigest()
    if len(diff)>524288:return dict(diff='Diff exceeds 512 KB. Inspect in the terminal.',stamp=digest,hunks=[])
    parts=re.split(b'(?m)(?=^@@ )',diff)
    return dict(diff=diff.decode(errors='replace'),stamp=digest,hunks=[s.decode(errors='replace') for s in parts[1:]])
def main():
    require(Path('.git').is_file() and Path(text('rev-parse','--show-toplevel')).resolve()==Path.cwd().resolve(),'Use a Studio task worktree.')
    if action=='status':return state()
    if action=='headFile':
        require(path and not Path(path).is_absolute() and all(p and not p.startswith('.') for p in path.split('/')), 'Invalid project path.')
        rev=text('rev-parse','HEAD')
        entry=git('ls-tree','-l','-z',rev,'--',':(literal)'+path)
        if not entry:return dict(commitBase=rev)
        header,_,key=entry.partition(b'\t')
        mode,kind,oid,size=header.split()
        require(key==path.encode()+b'\0' and mode in (b'100644',b'100755') and kind==b'blob' and int(size)<=65536,'Choose a text file under 64 KB.')
        data=git('cat-file','blob',oid.decode())
        require(b'\0' not in data,'Binary file.')
        return dict(commitBase=rev,headText=data.decode('utf8'))
    if action=='diff':return details()
    if action=='test':
        key=text('write-tree')
        with tempfile.TemporaryDirectory() as tmp:
            git('checkout-index','-a','--prefix='+tmp+'/')
            files={str(f.relative_to(tmp)):f.read_text() for f in Path(tmp).rglob('*') if f.is_file() and not f.is_symlink() and f.suffix.lower() in {'.py','.php','.phtml','.html','.htm','.js','.mjs','.cjs','.jsx','.css','.json'}}
            result=runpy.run_path(str(Path(__file__).with_name('runner.py')))['run_tests'](files)
        require(text('write-tree')==key,'Index changed during checks.')
        return dict(tested=key,passed=result['ok'],report=result['log'],scope=result.get('scope'))
    if action in ('stage','unstage','discard'):
        detail=details()
        require(args['stamp']==detail['stamp'],'The diff changed. Refresh before continuing.')
        index=args.get('hunk',-1)
        if index>=0:
            require(index<len(detail['hunks']) and not args.get('commit'),'Select a current change.')
            header=detail['diff'].split('@@ ',1)[0]
            require(not any(x in header for x in ['new file mode','deleted file mode','old mode','new mode']) and '\ufffd' not in detail['diff'],'Use the whole file action for this change.')
            patch=(header+detail['hunks'][index]).encode()
            flags=(['--cached'] if action!='discard' else [])+(['-R'] if action!='stage' else [])
            git('apply',*flags,'--check','-',raw=patch)
            git('apply',*flags,'-',raw=patch)
        else:
            file=':(literal)'+path
            if action=='stage':git('add','--',file)
            if action=='unstage':git('restore','--staged','--',file)
            if action=='discard':git('restore','--worktree','--',file)
    elif action=='commit':
        require(value.strip() and len(value)<2048 and text('write-tree')==args.get('tree'),'Check the staged changes and enter a message.')
        git('commit','-m',value)
    elif action in ('branch','switch','merge','rebase'):
        git('check-ref-format','--branch',value)
        require(not state()['changes'],'Commit or stash your changes first.')
        if action=='branch':git('switch','-c',value)
        else:
            require(value in state()['branches'],'Choose a local branch.')
            git(action,value)
    elif action=='cherry-pick':
        require(re.fullmatch('[a-f0-9]{40}',value) and not state()['changes'],'Pick a commit with a clean working tree.')
        git('cherry-pick',value)
    elif action in ('continue','abort'):
        op=state()['operation'];require(op,'Nothing to continue or abort.')
        git(op,'--'+action)
    elif action=='stash':git('stash','push','-u','-m',value or 'Studio checkpoint')
    elif action=='apply':
        require(re.fullmatch(r'stash@\{\d+\}',value) and not state()['changes'],'Apply a stash to a clean working tree.')
        git('stash','apply',value)
    elif action in ('ours','theirs'):
        require(path in state()['changes'],'Select a conflict.')
        git('restore','--'+action,'--worktree','--',':(literal)'+path)
    elif action=='push':
        st=state()
        require(st['remote'] and st['branch']==value and value not in ('main','master','production') and st['head']==args.get('commit'),'Check branch, revision and origin.')
        git('push','origin',st['head']+':refs/heads/'+value)
    else:raise ValueError('Unsupported Git action')
    return state()
try:
    result=main()
    if 'changes' in result:
        result['tree']=git('write-tree',ok=(0,1,128)).decode().strip()
        result['summary']=text('diff','--cached','--stat','--no-renames')
    print(json.dumps(result))
except Exception as e:
    print(json.dumps(dict(error=str(e)[:440] if isinstance(e,ValueError) else 'Git or the isolated runner stopped. Refresh and inspect the working tree.')))
