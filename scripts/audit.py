#!/usr/bin/env python3
"""Check the release allowlist, staged Git objects and extracted release data. Never print matched values."""
import argparse
import hashlib
import plistlib
from firebase_config import configuration
import math
from pathlib import Path
import re
import subprocess
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[1]
MANIFEST = 'scripts/release-files.txt'
BUNDLE = 'Shurongo.app/Contents/'
APP_FILES = {'Info.plist', 'MacOS/Shurongo', 'MacOS/olonghon-mcp', 'MacOS/investigation-relay', 'Resources/Olonghon-LICENSE', 'Resources/Olonghon.svg', 'Resources/ServerWatch.py', 'Helpers/croc', 'Helpers/shurongo', 'Resources/SwiftTerm-LICENSE', 'Helpers/ShurongoUpdater', 'Resources/croc-LICENSE', '_CodeSignature/CodeResources',
             'Resources/en.lproj/InfoPlist.strings', 'Resources/Brand.png', 'Resources/GoogleSignIn@2x.png', 'Resources/GoogleSignInDark@2x.png', 'Resources/Shurongo.icns'} | {
             'Resources/Terminal/' + x for x in ('index.html', 'LICENSE', 'Studio/.zshrc', 'Studio/completions', 'search.js', 'session.js', 'xterm.css', 'xterm.js')}
STUDIO_RESOURCES = {'Resources/Git-build.sh': 'scripts/studio-git.sh'}
APP_FILES.update({'MacOS/studio-runtime','Helpers/git','Helpers/git-remote-https',
                  'Resources/Git-COPYING','Resources/Git-source.tar.xz'})
STUDIO_RESOURCES.update({
    'Resources/Studio-Olonghon-LICENSE': 'Studio/Gate/embedded/LICENSE',
    'Resources/Studio-Web.Dockerfile': 'Studio/Web/Dockerfile',
    'Resources/studio-check.cjs': 'Studio/Web/check.cjs',
})
APP_FILES.update(STUDIO_RESOURCES)
APP_FILES.update({'MacOS/studio-gate', 'MacOS/studio-index', 'Resources/Prism-LICENSE',
                  'Resources/Studio-Web-LICENSES', 'Resources/studio-web.js', 'Resources/StudioGrammar.js'})
RULES = {
    'private or public key data': rb'-----BEGIN [A-Z0-9 ]{0,30}(?:PRIVATE KEY|PUBLIC KEY)-----\s+[A-Za-z0-9+/]{16,}|(?:ssh-ed25519|ssh-rsa|ecdsa-sha2-\S+) AAAA[A-Za-z0-9+/]{26,}',
    'access identifier': rb'(?:AKIA|ASIA|AIDA|AROA)[A-Z0-9]{16}',
    'service token': rb'(?:gh[pousr]_|github_pat_|glpat-|xox[baprs]-|sk-(?:proj-)?|AIza)[A-Za-z0-9_-]{20,}',
    # A NUL terminates a compiled string. Never join a scheme literal to
    # unrelated strings or machine code in the next part of a binary.
    'embedded login': rb'(?i)(?:https?|ssh|sftp|postgres|mysql)://[^\x00\s/:@]+:[^\x00\s/@]+@',
    'secret assignment': rb'''(?i)\b(?:aws_secret_access_key|aws_session_token|api[_-]?key|token|password|passphrase|secret)\s*[:=]\s*["']?[A-Za-z0-9+/._=-]{24,}''',
    'bearer token': rb'(?i)Bearer [A-Za-z0-9_.+/=-]{20,}',
    'user directory': rb'/(?:Users|home)/[^\s/]+/|/(?:private/)?var/(?:folders)/[a-z0-9]{2}/',
}
FORBIDDEN = re.compile(r'(?i)(?:^|/)(?:\.git/|\.ssh/|\.aws/|\.env(?:\.|$)|\.DS_Store|\._|__MACOSX/|id_(?:rsa|ed25519|ecdsa)|known_hosts|authorized_keys|credentials(?:\.|$)|\.netrc|secrets\.)|\.(?:key|pem|p12|pfx|p8|cer|crt|ppk|pub|kdbx|jks|log|sqlite|db|keychain-db)$')
def require(condition, reason):
    if not condition:
        sys.exit('Audit failed: ' + reason)

# Exact vendored assets. Verify both source and the files inside the final app.
RENDERER = {
    'Terminal/xterm.js': 'b23c1ec29a6108d85f9cfdc5ed1fa8502cb23b858cec500ad61eb81935a5ffa2',
    'Terminal/xterm.css': '0dd60056134e6a2994a86b59a1e9789b9f04e92924da109aef8c923acaf08ce5',
}

def check(name, data):
    for asset,digest in RENDERER.items():
        if name in (asset,BUNDLE+'Resources/'+asset):
            require(hashlib.sha256(data).hexdigest() == digest, 'unreviewed renderer asset ' + name)
    require(not FORBIDDEN.search(name), 'unexpected filename ' + name)
    if name == BUNDLE+'Resources/Git-source.tar.xz':
        require(hashlib.sha256(data).hexdigest() == '26c56c296b38c0695b26fa95f475f1d01704d2d38e73465ca30b0b2f5dc789d3', 'Git source archive mismatch')
    if name == BUNDLE+'Info.plist':
        # Only the Firebase Apple API key supplied to this build is a public client identifier.
        # Never exempt source files, unrelated Google keys, or other plist fields.
        info = plistlib.loads(data)
        if 'ShurongoFirebaseKey' in info:
            expected = configuration()
            require(expected and all(info.get(k) == v for k,v in expected.items()), 'unrecognized Firebase client')
            key = expected['ShurongoFirebaseKey'].encode()
            require(data.count(key) == 1, 'unexpected Firebase key count')
            data = data.replace(key,b'',1)
    for rule, pattern in RULES.items():
        inspected = data
        if name == BUNDLE+'Helpers/croc' and rule == 'service token':
            # Go string tables contain adjacent log messages and OpenSSH algorithm identifiers.
            for literal in (b'apply-disk-config', b'sk-' b'ssh-ed25519-cert-v01@openssh.com',
                            b'sk-' b'ecdsa-sha2-nistp256-cert-v01@openssh.com'):
                inspected = inspected.replace(literal, b' ')
        require(not re.search(pattern, inspected), name + ' · ' + rule)
    if name.endswith(('.swift','.md','.sh','.html','.js','.py','.yml','.css','.txt','.zshrc')):
        for token in re.findall(rb'[A-Za-z0-9_+/=-]{36,}',data):
            if token.startswith(b'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789'):
                continue
            entropy = sum(-p * math.log2(p) for p in (token.count(bytes([c])) / len(token) for c in set(token)))
            require(entropy < 4.65, name + ' · review a high-entropy string')

def git(repo,*args):
    return subprocess.check_output(['git','-C',str(repo),*args])

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--staged',type=Path)
    ap.add_argument('--zip',type=Path)
    ap.add_argument('--source-zip',type=Path)
    args = ap.parse_args()
    names = (ROOT / MANIFEST).read_text().splitlines()
    require(len(names) == len(set(names)) and MANIFEST in names, 'invalid manifest')
    for name in names:
        path = ROOT/name
        require(path.is_file() and not path.is_symlink() and path.resolve() == path and ROOT in path.resolve().parents, 'unsafe path ' + name)
        if not args.zip or args.staged: check(name,path.read_bytes())
    if not args.zip or args.staged: print('Source allowlist and patterns passed for',len(names),'files.')
    if args.staged:
        tracked = git(args.staged,'ls-files','-z').decode().strip('\0').split('\0')
        require(sorted(names) == sorted(tracked), 'Git index differs from manifest')
        for name in names:
            data = git(args.staged,'show',':'+name)
            require(data == (ROOT/name).read_bytes(), 'index mismatch in ' + name)
        print('Staged blobs match the reviewed files.')
    for path,expected in [(args.zip,{BUNDLE+x for x in APP_FILES}), (args.source_zip,{'Shurongo/'+x for x in names})]:
        if not path: continue
        with zipfile.ZipFile(path) as archive:
            entries = [i for i in archive.infolist() if not i.is_dir()]
            require(len(entries) == len(expected) and {i.filename for i in entries} == expected,'unexpected archive contents')
            for item in entries:
                require((item.external_attr >> 16) & 0o170000 != 0o120000, 'symlink')
                data = archive.read(item)
                check(item.filename,data)
                studio_file = STUDIO_RESOURCES.get(item.filename[len(BUNDLE):]) if path == args.zip else None
                if studio_file:
                    require(data == (ROOT/studio_file).read_bytes(), 'Studio resource mismatch in ' + studio_file)
                if item.filename == BUNDLE+'Resources/ServerWatch.py':
                    require(data == (ROOT/'Tools/ServerWatch.py').read_bytes(), 'Server watch mismatch')
                if item.filename == BUNDLE+'Resources/SwiftTerm-LICENSE':
                    require(data == (ROOT/'ThirdParty/SwiftTerm-LICENSE').read_bytes(), 'SwiftTerm license mismatch')
                if item.filename == BUNDLE+'Resources/Olonghon-LICENSE':
                    require(data == (ROOT/'ThirdParty/Olonghon/LICENSE').read_bytes(), 'Olonghon license mismatch')
                if path == args.source_zip:
                    require(data == (ROOT/item.filename[len('Shurongo/'):]).read_bytes(), 'archive mismatch')
        print('Archive contents and patterns passed for',path.name)

if __name__ == '__main__':
    main()
