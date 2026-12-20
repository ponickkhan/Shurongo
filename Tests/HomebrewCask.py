"""Check the release-to-cask mapping offline without installing Homebrew."""
import hashlib
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import zipfile


def check(root, tag, short, build, *, embedded=None, valid=True):
    name = f'Shurongo-{tag[1:]}-macOS-universal.zip'
    archive = root / name
    info = dict(CFBundleIdentifier='local.shurongo.workspace', ShurongoReleaseTag=embedded or tag,
                CFBundleShortVersionString=short, CFBundleVersion=build)
    with zipfile.ZipFile(archive, 'w') as package:
        package.writestr('Shurongo.app/Contents/Info.plist', plistlib.dumps(info))
    result = subprocess.run([sys.executable, '-I', 'scripts/homebrew/render.py', tag, archive],
                            capture_output=True, text=True, check=False)
    if not valid:
        assert result.returncode and not result.stdout and 'ValueError' in result.stderr
        return
    assert result.returncode == 0, result.stderr
    lines = result.stdout.splitlines()
    assert '  auto_updates true' in lines
    assert f'  version "{short},{build}"' in lines
    assert f'  url "https://github.com/ponickkhan/Shurongo/releases/download/{tag}/{name}"' in lines
    assert f'  sha256 "{hashlib.sha256(archive.read_bytes()).hexdigest()}"' in lines


with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    check(root, 'v0.1.1-beta.14', '0.1.1', '16')
    check(root, 'v0.1.1-beta.15', '0.1.1', '17')
    check(root, 'v0.1.1', '0.1.1', '18')
    check(root, 'v0.1.1-beta.15', '0.1.1', '', valid=False)
    check(root, 'v0.1.1-beta.15', '0.1.2', '17', valid=False)
    check(root, 'v0.1.1-beta.15', '0.1.1', '17', embedded='v0.1.1-beta.14', valid=False)
print('PASS cask uses the installed build for detection and the release tag for the verified archive')
