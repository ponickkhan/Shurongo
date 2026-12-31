"""Import a pinned, offline project. Never create refs in the selected source."""
import json, os, re, shutil, subprocess, sys, tempfile, uuid
from pathlib import Path

def require(ok, reason):
    if not ok: raise ValueError(reason)

def git(folder,*args,protocol='',timeout=25):
    env=dict(PATH='/usr/bin:/bin',HOME='/var/empty',GIT_CONFIG_NOSYSTEM='1',GIT_CONFIG_GLOBAL='/dev/null',
             GIT_ALLOW_PROTOCOL=protocol, GIT_TERMINAL_PROMPT='0', GIT_OPTIONAL_LOCKS='0', LC_ALL='C')
    cmd=[os.environ.get("STUDIO_GIT","/usr/bin/git"),'-c','core.hooksPath=/dev/null','-c','core.fsmonitor=false',
         '-c','credential.helper=','-c','http.followRedirects=false','-c','submodule.recurse=false',*args]
    p=subprocess.run(cmd,cwd=folder,env=env,timeout=timeout,capture_output=True,stdin=subprocess.DEVNULL)
    require(p.returncode==0,"Git could not open this revision. Check the repository, available space and network for public URLs.")
    return p.stdout.decode().strip()

def new_task(folder,title,sha):
    repo=folder/'Repository'
    require(re.fullmatch('[0-9a-f]{40}',sha) and git(repo,'rev-parse','HEAD')==sha,'Base revision changed. Import a fresh copy.')
    key=uuid.uuid4().hex[:12]
    branch='studio/'+key
    git(repo,'worktree','add','-q','-b',branch,str(folder/key),sha)
    return dict(id=key,title=title,origin=sha,branch=branch,client='Terminal')

def prepare(parent,source):
    if source.startswith('/'):
        src=Path(source).resolve(strict=True)
        require(src.is_dir() and (src/'.git').is_dir() and not (src/'.git').is_symlink(),'Choose the root of a Git checkout with a .git folder.')
        source=str(src); name=src.name; provider='file'
        expected=git(src,'rev-parse','--verify','HEAD')
        require(re.fullmatch('[0-9a-f]{40}',expected),'Choose a repository with a commit.')
    else:
        match=re.fullmatch(r'https://github\.com/([a-zA-Z0-9][\w.-]{0,99})/([a-zA-Z0-9_][a-zA-Z0-9_.-]{0,99})/?',source,re.ASCII)
        require(match,'Use a public https://github.com/owner/repository URL without credentials or parameters.')
        name=match[2].removesuffix('.git');provider='https'
    require(name and len(name)<140 and all(c.isprintable() for c in name),'Choose a repository with a readable name.')
    parent.mkdir(mode=0o700,parents=True,exist_ok=True)
    folder=parent/str(uuid.uuid4())
    folder.mkdir(mode=0o700)
    try:
        repo=folder/'Repository'
        git(folder,'clone','-q','--no-local','--no-checkout','--no-tags','--single-branch','--no-recurse-submodules','--',source,'Repository',protocol=provider,timeout=150)
        sha=git(repo,'rev-parse','HEAD')
        require(provider!='file' or sha==expected,'The source changed during import. Try again.')
        branch=git(repo,'branch','--show-current') or 'Detached'
        git(repo,'remote','remove','origin')
        git(repo,'config','core.hooksPath','/dev/null')
        git(repo,'config','core.fsmonitor','false')
        listing=git(repo,'ls-tree','-rlz','HEAD').rstrip('\0').split('\0')
        total=0; paths=set()
        for entry in listing:
            props,sep,file=entry.partition('\t')
            require(sep and props.split()[0] in ('100644','100755'),'Studio cannot import symbolic links or Git submodules.')
            size=int(props.split()[-1])
            total+=size
            require(size<=16777216 and total<=67108864,'Choose a smaller project (16 MB per file, 64 MB checkout).')
            require(file.isprintable() and not file.startswith('/') and not set(file.lower().split('/')) & {'.','..','.git',''},'Unsupported path in this repository.')
            paths.update(Path(file).parents)
            require(len(paths)+len(listing)<=1500,'Choose a smaller project with up to 1,500 files and folders.')
        git(repo,'checkout','-q','--detach',sha)
        git(repo,'restore','--source=HEAD','--staged','--worktree','--','.')
        first=new_task(folder,'Workspace',sha)
        public=source.removeprefix('https://github.com/').rstrip('/').removesuffix('.git') if provider=='https' else None
        item=dict(id=folder.name,name=name,branch=branch,sha=sha,publicName=public,initial=first)
        tmp=folder/'metadata.tmp';tmp.write_text(json.dumps(item));tmp.rename(folder/'project.json')
        return item
    except BaseException:
        shutil.rmtree(folder,ignore_errors=True)
        raise
if __name__=='__main__':
    try:
        _,action,location,value=sys.argv
        folder=Path(location).resolve()
        if action=='import':res=prepare(folder,value)
        elif action=='new':
            info=json.loads((folder/'project.json').read_text())
            res=new_task(folder,value,info['sha'])
        else:raise ValueError('Unknown repository action')
        print(json.dumps(res))
    except (ValueError, OSError, subprocess.TimeoutExpired) as error:
        print(json.dumps(dict(error=str(error) if type(error)==ValueError else 'Cannot read the repository. Choose an accessible Git checkout or retry the public download.')))
