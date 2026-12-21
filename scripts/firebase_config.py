"""Copy only validated Firebase Apple client identifiers into the signed app."""
import os
from pathlib import Path
import plistlib
import re
import sys


def configuration():
    override = os.environ.get('SHURONGO_FIREBASE_PLIST')
    path = Path(override) if override else Path(__file__).resolve().parents[1]/'build/GoogleService-Info.plist'
    if not override and not path.exists():
        return {}
    try:
        source = plistlib.loads(path.read_bytes())
        if not isinstance(source, dict) or source.get('BUNDLE_ID') != 'local.shurongo.workspace':
            raise ValueError
        project, key, client = (source[k] for k in ('PROJECT_ID','API_KEY','CLIENT_ID'))
        scheme = '.'.join(reversed(client.split('.')))
        if (not re.fullmatch('[a-z][a-z0-9-]{4,28}[a-z0-9]', project)
                or not re.fullmatch('AIza[A-Za-z0-9_-]{35}', key)
                or not re.fullmatch(r'[0-9]+-[a-z0-9]+\.apps\.googleusercontent\.com', client)
                or source.get('REVERSED_CLIENT_ID') != scheme):
            raise ValueError
    except (ValueError, OSError, TypeError, KeyError, AttributeError, plistlib.InvalidFileException):
        sys.exit('Check the Firebase Apple plist for local.shurongo.workspace. Enable Google sign-in and download the updated plist.')
    return {'ShurongoProject': project, 'ShurongoFirebaseKey': key, 'GIDClientID': client,
            'CFBundleURLTypes': [{'CFBundleURLName': 'Shurongo', 'CFBundleTypeRole': 'Editor', 'CFBundleURLSchemes': [scheme]}]}


if __name__ == '__main__':
    info = Path(sys.argv[1])
    config = configuration()
    if os.environ.get('SHURONGO_FIREBASE_USAGE') == '1':
        if not config or os.environ.get('SHURONGO_USAGE_URL'):
            sys.exit('Firebase reporting requires a Firebase client and no standalone usage URL.')
        config['ShurongoFirebaseUsage'] = True
    if config:
        metadata = plistlib.loads(info.read_bytes())
        metadata.update(config)
        info.write_bytes(plistlib.dumps(metadata))
        print('Firebase Apple client configured for', config['ShurongoProject'])
    else:
        print('Local workspace build. No Firebase client configured.')
