#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ ! -d .git && -d dist/Shurongo/.git ]]; then cd dist/Shurongo; fi
export GH_PAGER=cat GIT_PAGER=cat PAGER=cat GH_NO_UPDATE_NOTIFIER=1
export CLANG_MODULE_CACHE_PATH="$PWD/build/modules"
mkdir -p build/modules dist
exec python3 -u - "$@" <<'PY'
from pathlib import Path
import os,sys,subprocess as sp,tempfile,time,re,shutil,hashlib,plistlib,base64,json
root=Path.cwd()
repo='ponickkhan/Shurongo'
tap='ponickkhan/homebrew-tap'
base='https://github.com/'+repo
site='https://ponickkhan.github.io/Shurongo/'
start=time.monotonic()
local=sys.argv[1:]==['--check']
tty=sys.stdout.isatty() and os.getenv('TERM')!='dumb'
log=tempfile.NamedTemporaryFile(dir='build',prefix='publish-',suffix='.log',delete=False,buffering=0)
def style(text,code):
    return f'\033[{code}m{text}\033[0m' if tty and 'NO_COLOR' not in os.environ else text
def elapsed(since):
    minutes,seconds=divmod(int(time.monotonic()-since),60)
    return f'{minutes}:{seconds:02d}'
def clear():
    if tty: print('\r\033[K',end='')
def progress(label,since):
    if tty:
        width=max(1,shutil.get_terminal_size().columns-16)
        clear()
        print(style(f'     {elapsed(since)}  {label[:width]}','2'),end='')
def step(n,label):
    clear()
    prefix='CHECK' if local else f'{n}/6'
    print(style(prefix,'36')+'  '+style(label,'1'))
    log.write(f'\n{prefix}  {label}\n'.encode())
def note(label):
    clear()
    print('     '+label)
def require(ok,msg):
    if not ok:
        clear()
        sys.exit(style('Stopped','31')+'  '+msg+'\nLog  '+log.name)
def run(*args,cwd=root,env=None,read=False,label=None):
    command=Path(args[0]).name
    label=label or command
    log.write(f'\n[{elapsed(start)}] {label}\n'.encode())
    offset=log.tell()
    began=time.monotonic()
    try:
        child=sp.Popen(args,cwd=cwd,env=env,stdout=sp.PIPE if read else log,stderr=log)
        while True:
            try: result=child.communicate(timeout=1 if tty else None)[0]; break
            except sp.TimeoutExpired: progress(label,began)
        if child.returncode:
            with open(log.name,'rb') as details:
                details.seek(max(offset,log.tell()-8192))
                lines=details.read().decode(errors='replace').strip().splitlines()
            # Swift may flush compiler warnings after the actual site error.
            errors=[line for line in lines if line.startswith('Site check failed')]
            require(False,label+' failed.\n'+'\n'.join(errors or lines[-8:]))
        if read: return result.decode().strip()
    except OSError as error:
        require(False,str(error))
    except KeyboardInterrupt:
        require(False,'Interrupted. Rerun publish.sh to resume.')
    finally:
        if time.monotonic()-began>=1: clear()
def get(*args,**kw): return run(*args,read=True,**kw)
def git(*args,**kw): return get('git',*args,**kw)
def digest(path): return hashlib.sha256(path.read_bytes()).hexdigest()
def fingerprint():
    h=hashlib.sha256()
    for name in Path('scripts/release-files.txt').read_text().splitlines():
        if name.startswith(('Sources/','Studio/','Terminal/','Assets/','Tools/','ThirdParty/','scripts/','build.sh')):
            h.update(name.encode()); h.update(Path(name).read_bytes())
    # Include the public client configuration even though the plist isn't in Git.
    from scripts.firebase_config import configuration
    h.update(plistlib.dumps(configuration()))
    h.update(plistlib.dumps(dict(firebaseUsage=os.getenv('SHURONGO_FIREBASE_USAGE')=='1',usageURL=os.getenv('SHURONGO_USAGE_URL',''))))
    h.update(Path('scripts/firebase_config.py').read_bytes())
    h.update(os.getenv('SHURONGO_SIGN_IDENTITY','').encode())
    return h.hexdigest()
def commit_files(directory,paths,message):
    run('git','add','--',*paths,cwd=directory)
    if git('diff','--cached','--name-only',cwd=directory):
        run('git','-c','user.name=Shurongo','-c','user.email=release@shurongo.invalid','-c','commit.gpgSign=false','commit','-m',message,cwd=directory)
require(sys.argv[1:] in ([],['--check']), 'Usage: bash publish.sh [--check]')
tag=re.search(r'ShurongoReleaseTag</key><string>(v[0-9]+\.[0-9]+\.[0-9]+(?:-beta\.[1-9][0-9]*)?)</string>',Path('build.sh').read_text())[1]
version=tag[1:]
title=Path('BETA.md').read_text().splitlines()[0].removeprefix('# ').strip()
require(title.startswith('Shurongo ') and version in Path('BETA.md').read_text(),'Review BETA.md title and version.')
filename=f'Shurongo-{version}-macOS-universal.zip'
archive=Path('dist')/filename
dmg=archive.with_suffix('.dmg')
assets=[archive,Path(str(archive)+'.sha256'),Path(str(archive)+'.sig'),dmg,Path(str(dmg)+'.sha256')]
stamp=Path('build')/(filename+'.json')
commit=git('rev-parse','HEAD')
print('\n'+style(title,'1')+'   macOS · Apple silicon and Intel')
print(style('Log  '+log.name,'2')+'\n')
step(1,'Review source and preview the website')
require(git('remote','get-url','origin')==base+'.git','Unexpected origin.')
if sys.argv[1:] == ['--check']:
    require(not git('diff','--name-only'),'Stage reviewed edits before the local check.')
else:
    require(not git('status','--porcelain'),'Commit reviewed changes before publishing.')
run('python3','scripts/audit.py','--staged','.')
require(dmg.name in Path('site/index.html').read_text(),'Update the release version in site/index.html.')
for file in ['site/install.html','README.md','BETA.md']:
    require(filename in Path(file).read_text(),f'Update the release version in {file}.')
for tool in ['gh','go','swift','ruby','codesign','lipo','curl','node','npm']:
    require(shutil.which(tool),'Missing '+tool)
with tempfile.TemporaryDirectory() as work:
    tmp=Path(work)
    pages=tmp/'pages'; pages.mkdir()
    for name in Path('scripts/release-files.txt').read_text().splitlines():
        path=Path(name)
        if path.parent==Path('site') and path.suffix in ['.png','.css','.js','.mp4','.vtt']:
            shutil.copyfile(path,pages/path.name)
    for shot in ['menu','monitor','chat','studio','compose','snippets','agents','queue','policy','approval','audit','overview','projects','hosts','files','follow','tunnels','palette','share','select','account','history','recovered','repair','security','poster','studio-demo','tour']:
        for theme in ['','-light']:
            media=pages/(shot+theme+('.mp4' if shot=='tour' else '.png'))
            require(media.is_file() and media.stat().st_size>0,'Missing site media '+media.name)
    for stem in ('studio-work','studio-split','studio-check','studio-poster'):
        for suffix in ('','-light'):
            require((pages/(stem+suffix+'.png')).is_file(),'Missing preview '+stem+suffix)
    for media in ('studio-demo.mp4','studio-demo-light.mp4','studio-demo.en.vtt','studio-work.mp4','studio-work-light.mp4','studio-work.en.vtt'):
        require((pages/media).is_file() and (pages/media).stat().st_size>0,'Missing Studio walkthrough '+media)
    shutil.copyfile('Assets/Shurongo-Midnight.png',pages/'brand.png')
    (pages/'.nojekyll').touch()
    documents={}
    for path in Path('site').glob('*.html'):
        document=path.read_text().replace('../Assets/Shurongo-Midnight.png','brand.png')
        document=document.replace('download href="Shurongo-',f'href="{base}/releases/download/{tag}/Shurongo-')
        for f in ['../LICENSE','BETA.md','SECURITY.md']:
            document=document.replace(f'href="{f}"',f'href="{base}/blob/main/{Path(f).name}"')
        documents[path.name]=document
        (pages/path.name).write_text(document)
    html=documents['index.html']
    for name,document in documents.items():
        for href in re.findall(r'(?:href|src)="([^"]+)"',document):
            if href.startswith('https://'): continue
            target,_,anchor=href.partition('#')
            require((pages/(target or name)).is_file(),f'Missing site file {href} in {name}')
            if anchor:
                require(f'id="{anchor}"' in documents.get(target or name,''),f'Missing section {href} in {name}')
    downloads=set(re.findall(r'href="'+re.escape(base+'/releases/download/'+tag+'/')+r'([^"]+)"','\n'.join(documents.values())))
    require(downloads=={a.name for a in assets if a.suffix!='.sig'},'Check landing page download URLs.')
    require(f'href="{site}"' in Path('README.md').read_text() and f'content="{site}"' in html,'Check the website links.')
    require(site in get('bash','scripts/github-about.sh','--preview'),'Check the GitHub About homepage.')
    for name in ['style.css','install.js']:
        require((pages/name).read_text().strip() in html,'Refresh the inline copy of '+name)
    # The first screen must survive a missing or stale external screenshot.
    hero='data-shot="poster" src="poster.png" data-light-src="poster-light.png"'
    require(html.count(hero)==1,'Check the primary screenshot and its light variant.')
    image=base64.b64encode((pages/'poster.png').read_bytes()).decode('ascii')
    html=html.replace(hero,hero.replace('src="poster.png"',f'src="data:image/png;base64,{image}"'))
    (pages/'index.html').write_text(html)
    run('swift','Tests/SitePreview.swift',pages,label='Checking light and dark layouts')
    note('✓ Source audit, both themes, screenshots and download links')
    if sys.argv[1:]:
        run('python3','scripts/update_feed.py',tag,pages/'updates.json')
        preview=root/'build/site-preview'
        if preview.exists(): shutil.move(preview,tmp/'previous-preview')
        shutil.copytree(pages,preview)
        print(f'\nLocal checks passed in {elapsed(start)}. No network or Keychain access.')
        sys.exit(0)
    run('gh','api','repos/'+repo,'--jq','.html_url',label='Checking GitHub access')
    remote=git('ls-remote','origin','refs/tags/'+tag)
    require(not remote or remote.split()[0]==commit,'Tag already belongs to a different commit. Bump the version.')
    step(2,'Check signing permissions and prepare the universal build')
    # Use a dedicated executable so approving a release never trusts the Swift interpreter.
    signer_tool=tmp/'ShurongoReleaseSigner'
    run('swiftc','-O','Tools/SignUpdate.swift','-o',signer_tool,label='Preparing the release signer')
    run('codesign','--force','--options','runtime','--sign','-',signer_tool)
    run('codesign','--verify','--strict',signer_tool)
    def signer(*args):
        label='Signing the update' if args[0]=='sign' else 'Checking Keychain permissions'
        return get(signer_tool,*args,label=label)
    # Public Ed25519 verification key shipped in Beta 9 and 9.1. Packaging
    # needs only these public bytes. The signer checks the pair before signing.
    key=base64.b64encode(bytes.fromhex('adb5465aae5203f0497d74565f987ede4695599af672236859ca1b8cee40c357')).decode('ascii')
    signer('check-access')
    os.environ['SHURONGO_UPDATE_PUBLIC_KEY']=key
    state=json.loads(stamp.read_text()) if stamp.exists() else {}
    cache=fingerprint()
    if archive.exists() and state.get('inputs')==cache and state.get('key')==key and state.get('zip')==digest(archive):
        note('✓ Reusing the matching ZIP and rechecking its contents')
        if state.get('commit')!=commit:
            run('bash','test.sh',label='Running regression tests')
        run('python3','scripts/audit.py','--zip',archive,label='Auditing the archive')
    else:
        require(not remote,'The release tag already exists. Recover the original package before retrying.')
        run('bash','scripts/release.sh','--reviewed',label='Running tests and building both architectures')
        stamp.write_text(json.dumps(dict(inputs=cache,key=key,zip=digest(archive),commit=commit)))
    step(3,'Verify the app and sign the update')
    run('shasum','-a','256','-c',assets[1].name,cwd=root/'dist')
    run('unzip','-q',archive,'-d',tmp/'build')
    app=tmp/'build/Shurongo.app'
    run('codesign','--verify','--deep','--strict',app)
    for name in ['MacOS/Shurongo','MacOS/olonghon-mcp','MacOS/investigation-relay','MacOS/studio-gate','MacOS/studio-index','MacOS/studio-runtime','Helpers/git','Helpers/git-remote-https','Helpers/shurongo','Helpers/croc','Helpers/ShurongoUpdater']:
        run('lipo',app/'Contents'/name,'-verify_arch','arm64','x86_64')
    run('python3','-I','Tests/ProjectTools.py',app,label='Testing bundled MCP tool permissions')
    run('bash','scripts/share-helper-check.sh',app/'Contents/Helpers/croc','arm64','x86_64')
    info=plistlib.loads((app/'Contents/Info.plist').read_bytes())
    require(info['ShurongoReleaseTag']==tag and info['ShurongoUpdateKey']==key,'Unexpected app version or update key.')
    require(info.get('ShurongoFirebaseUsage',False)==(os.getenv('SHURONGO_FIREBASE_USAGE')=='1') and
            info.get('ShurongoUsageURL','')==os.getenv('SHURONGO_USAGE_URL',''),'Review reporting configuration before signing.')
    if tag in ('v0.1.1-beta.16','v0.1.1-beta.17','v0.1.1-beta.18','v0.1.1-beta.19','v0.1.1-beta.20','v0.1.1-beta.21','v0.1.1-beta.22'):
        require(info.get('ShurongoFirebaseUsage') is True and info.get('ShurongoProject')=='shurongo-93831'
                and 'ShurongoUsageURL' not in info,'This beta expects the Shurongo Firebase pilot configuration.')
    run('python3',root/'Tests/ShareRelay.py',cwd=tmp,label='Testing two simultaneous transfers')
    note('✓ Both architectures, updater and local file sharing')
    # A run interrupted after signing can resume without requesting key access twice.
    # Always check the access policy and verify the signature over this tag and ZIP.
    if Path(str(archive)+'.sig').is_file():
        note('Checking the existing update signature against this exact build')
    else:
        note(style('Keychain · Choose Allow for ShurongoReleaseSigner this time only.','1'))
        note('Always Allow adds a trusted app and stops publication.')
        signer('sign',tag,archive,key)
    signer('check-access')
    run('swift','Tools/VerifyUpdate.swift',tag,archive,key,label='Verifying the signed ZIP')
    # Validate the app's own version and build before publishing any artifacts.
    rendered=get('python3','-I','scripts/homebrew/render.py',tag,archive)
    require(digest(archive) in rendered and archive.name in rendered,'Unexpected cask format.')
    (tmp/'shurongo.rb').write_text(rendered+'\n')
    run('ruby','-c',tmp/'shurongo.rb')
    # Keep the exact public disk image on retries. The image embeds timestamps.
    state=json.loads(stamp.read_text())
    if dmg.exists() and state.get('dmg')==digest(dmg):
        run('hdiutil','verify',dmg)
    else:
        require(not remote,'Recover the original disk image before retrying a tagged release.')
        run('bash','scripts/dmg.sh',app,dmg,label='Preparing the disk image')
        state['dmg']=digest(dmg)
        stamp.write_text(json.dumps(state))
    run('shasum','-a','256','-c',assets[4].name,cwd=root/'dist')
    require(not git('status','--porcelain') and git('rev-parse','HEAD')==commit,'Source changed during build.')
    step(4,'Publish the GitHub release and verify downloads')
    notes=Path('BETA.md').read_text()
    for path in ['Studio/README.md','docs/Guide.md','docs/Persistent-Terminals.md','docs/ProjectTools.md','docs/Beta9-Projects.md','SECURITY.md']:
        notes=notes.replace(']('+path+')',f']({base}/blob/{tag}/{path})')
    (tmp/'notes').write_text(notes)
    if not git('tag','--list',tag): run('git','tag',tag,commit)
    require(git('rev-parse',tag)==commit,'Local tag mismatch.')
    run('git','push','--atomic','origin',commit+':refs/heads/main','refs/tags/'+tag)
    if sp.run(['gh','release','view',tag,'-R',repo],stdout=sp.DEVNULL,stderr=sp.DEVNULL).returncode:
        run('gh','release','create',tag,*assets,'-R',repo,'--verify-tag',*(['--prerelease','--latest=false'] if '-beta.' in tag else []),'--title',title+' for macOS','--notes-file',tmp/'notes')
    status=json.loads(get('gh','release','view',tag,'-R',repo,'--json','isDraft,isPrerelease,assets'))
    require(status['isPrerelease'] == ('-beta.' in tag) and not status['isDraft'],'Check the prerelease status on GitHub before retrying.')
    existing={asset['name'] for asset in status['assets']}
    missing=[file for file in assets if file.name not in existing]
    if missing:
        note('Resuming missing uploads…')
        run('gh','release','upload',tag,*missing,'-R',repo)
    for asset in assets:
        run('curl','-fsSL','--retry','3','--retry-all-errors','--connect-timeout','20','--max-time','600','--proto','=https',base+'/releases/download/'+tag+'/'+asset.name,'-o',tmp/asset.name,label='Checking '+asset.name)
        require(digest(asset)==digest(tmp/asset.name),'Download mismatch. Tap unchanged.')
    note('✓ All five public files match the local release')
    step(5,'Publish the website and in-app update feed')
    checkout=tmp/'web'
    run('git','clone','--quiet','--depth','1','-b','gh-pages',base+'.git',checkout)
    run('python3','scripts/update_feed.py',tag,pages/'updates.json','--archive',archive,'--previous',checkout/'updates.json')
    for obsolete in ['picker.png','preview.js']:
        if (checkout/obsolete).exists(): run('git','rm','--',obsolete,cwd=checkout)
    for f in pages.iterdir(): shutil.copyfile(f,checkout/f.name)
    commit_files(checkout,[f.name for f in pages.iterdir()],'Publish Shurongo '+version)
    run('git','push','origin','HEAD:gh-pages',cwd=checkout)
    run('bash','scripts/github-about.sh','--apply',label='Checking GitHub About, website and topics')
    step(6,'Update the Homebrew tap')
    checkout=tmp/'tap'
    run('git','clone','--quiet','--depth','1','https://github.com/'+tap+'.git',checkout)
    cask=checkout/'Casks/shurongo.rb'
    shutil.copyfile(tmp/'shurongo.rb',cask)
    instructions=Path('scripts/homebrew/README.md').read_text()
    (checkout/'README.md').write_text(re.sub(r'/releases/tag/v[0-9a-z.-]+','/releases/tag/'+tag,instructions))
    run('ruby','-c',cask)
    commit_files(checkout,['Casks/shurongo.rb','README.md'],'Update Shurongo to '+version)
    run('git','push','origin','HEAD:main',cwd=checkout)
    # Check the actual URLs visitors receive, including both theme variants.
    from concurrent.futures import ThreadPoolExecutor
    waiting={p.name:digest(p) for p in pages.iterdir() if p.name!='.nojekyll'}
    waiting['']=waiting['index.html']
    def deployed(path):
        target=tmp/('live-'+(path or 'home'))
        timeout='150' if path.endswith('.mp4') else '12'
        result=sp.run(['curl','-fsSL','--compressed','--proto','=https','--connect-timeout','12','--max-time',timeout,site+path,'-o',target],stderr=log)
        return result.returncode==0 and digest(target)==waiting[path]
    began=time.monotonic()
    deadline=began+420
    note('Checking the live page and its assets…')
    with ThreadPoolExecutor(max_workers=5) as pool:
        while waiting and time.monotonic()<deadline:
            paths=[''] if '' in waiting else list(waiting)
            for path,ok in zip(paths,pool.map(deployed,paths)):
                if ok: del waiting[path]
            if not waiting: break
            if paths==[''] and '' not in waiting: continue
            progress(f'Waiting for GitHub Pages · {len(waiting)} URLs left',began)
            time.sleep(10)
    require(not waiting,'Release and tap published. Pages verification pending for '+', '.join(site+p for p in waiting))
clear()
print('\n'+style(f'✓ Published {tag} in {elapsed(start)}','32'))
print(base+'/releases/tag/'+tag+'\n'+site)
PY
