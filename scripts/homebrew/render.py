"""Render the tap from the verified release ZIP, keeping tag and bundle version distinct."""
import hashlib
from pathlib import Path
import plistlib
import re
import sys
import zipfile

TEMPLATE = Path(__file__).parent / 'Casks/shurongo.rb'


def render(tag, archive):
    match = re.fullmatch(r'v(\d+\.\d+\.\d+)(?:-beta\.[1-9]\d*)?', tag, re.ASCII)
    if not match or archive.name != 'Shurongo-' + tag[1:] + '-macOS-universal.zip':
        raise ValueError('Expected the universal ZIP for the release tag')
    with zipfile.ZipFile(archive) as package:
        info = plistlib.loads(package.read('Shurongo.app/Contents/Info.plist'))
    short = info.get('CFBundleShortVersionString')
    build = info.get('CFBundleVersion')
    if (info.get('CFBundleIdentifier') != 'local.shurongo.workspace' or
            info.get('ShurongoReleaseTag') != tag or short != match[1] or
            not isinstance(build, str) or not re.fullmatch(r'[1-9][0-9]*', build)):
        raise ValueError('Release tag and app version or build do not match')
    fields = {
        'version': f'{short},{build}',
        'sha256': hashlib.sha256(archive.read_bytes()).hexdigest(),
        'url': f'https://github.com/ponickkhan/Shurongo/releases/download/{tag}/{archive.name}',
    }
    text = TEMPLATE.read_text()
    if text.splitlines().count('  auto_updates true') != 1:
        raise ValueError('Cask must compare the installed app build')
    for field, value in fields.items():
        text, count = re.subn(rf'(?m)^  {field} "[^"]+"$', f'  {field} "{value}"', text)
        if count != 1:
            raise ValueError('Unexpected cask field ' + field)
    return text


if __name__ == '__main__':
    print(render(sys.argv[1], Path(sys.argv[2])), end='')
