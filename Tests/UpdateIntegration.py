"""macOS desktop check. Run from the repository root with python3 -I Tests/UpdateIntegration.py."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import os
import plistlib
import shutil
import subprocess as sp
import sys
import tempfile
import threading
import time
import uuid

# Use a unique identity so Launch Services can never reopen an installed copy.
# Redirect only the two hardcoded network origins in throwaway test sources.
bundle_id = 'local.shurongo.test.update.' + uuid.uuid4().hex
tag = 'v0.1.1-beta.14'
archive_name = 'Shurongo-' + tag[1:] + '-macOS-universal.zip'
path = '/releases/download/' + tag + '/' + archive_name
requests = []
responses = {}


class LocalRelease(BaseHTTPRequestHandler):
    def do_GET(self):
        requests.append(self.path)
        data = responses.get(self.path)
        if data is None:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def run(*args, **kwargs):
    sp.run(args, check=True, timeout=90, **kwargs)


with tempfile.TemporaryDirectory() as tmp, ThreadingHTTPServer(('127.0.0.1', 0), LocalRelease) as server:
    work = Path(tmp).resolve()
    origin = 'http://127.0.0.1:' + str(server.server_port)
    os.environ['CLANG_MODULE_CACHE_PATH'] = str(Path('build/modules').resolve())
    for source in ['Sources/Updates.swift', 'Sources/UpdateInstall.swift', 'Tools/Updater.swift']:
        text = Path(source).read_text()
        assert 'api.github.com' not in text and 'brew' not in text.lower()
        text = text.replace('local.shurongo.workspace', bundle_id)
        text = text.replace('https://ponickkhan.github.io/Shurongo/updates.json', origin + '/updates.json')
        text = text.replace('https://github.com/ponickkhan/Shurongo/releases/download/', origin + '/releases/download/')
        (work / Path(source).name).write_text(text)
    (work / 'Client.swift').write_text('''
import Foundation
@main struct Client {
    @MainActor static func main() async throws {
        if ReleaseVersion.installed?.tag == "v0.1.1-beta.14" {
            let marker = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("reopened")
            try Data("updated".utf8).write(to:marker)
            try await Task.sleep(for:.milliseconds(500))
            return
        }
        let suite = Bundle.main.bundleIdentifier! + ".fixture"
        let preferences = UserDefaults(suiteName:suite)!
        defer { preferences.removePersistentDomain(forName:suite) }
        let check = UpdateCenter(defaults:preferences)
        await check.check(manual:true)
        guard let update = check.latest, update.tag == "v0.1.1-beta.14" else { fatalError(check.failure ?? "bad feed") }
        let installer = UpdateInstaller()
        installer.prepare(update)
        while installer.running { try await Task.sleep(for:.milliseconds(50)) }
        guard installer.ready == update else { fatalError(installer.failure ?? "not ready") }
        try installer.startHelper()
    }
}
''')
    (work / 'Sign.swift').write_text(r'''
import Foundation
import CryptoKit
let key = Curve25519.Signing.PrivateKey()
print(key.publicKey.rawRepresentation.base64EncodedString())
fflush(stdout)
guard let path = readLine() else { exit(1) }
let digest = SHA256.hash(data:try Data(contentsOf:URL(fileURLWithPath:path)))
let proof = Data("v0.1.1-beta.14\n".utf8) + Data(digest)
try key.signature(for:proof).write(to:URL(fileURLWithPath:path+".sig"))
''')
    common = ['swiftc', '-parse-as-library', work/'Updates.swift', work/'UpdateInstall.swift']
    run(*common, work/'Client.swift', '-o', work/'Client')
    run(*common, work/'Updater.swift', '-o', work/'Helper')
    run('swiftc', work/'Sign.swift', '-o', work/'Sign')
    with sp.Popen([work/'Sign'], stdin=sp.PIPE, stdout=sp.PIPE, text=True) as signer:
        public = signer.stdout.readline().strip()
        assert len(public) == 44
        for name, version in [('original', 'v0.1.1-beta.13'), ('new', tag)]:
            app = work/name/'Shurongo.app'
            contents = app/'Contents'
            for subdir, src, dst in [('MacOS', 'Client', 'Shurongo'), ('Helpers', 'Helper', 'ShurongoUpdater')]:
                (contents/subdir).mkdir(parents=True)
                shutil.copy2(work/src, contents/subdir/dst)
            info = dict(CFBundleIdentifier=bundle_id, CFBundleExecutable='Shurongo', CFBundlePackageType='APPL',
                        ShurongoUpdateKey=public, ShurongoReleaseTag=version, LSUIElement=True)
            (contents/'Info.plist').write_bytes(plistlib.dumps(info))
            run('codesign', '--force', '--deep', '--sign', '-', app)
        archive = work/archive_name
        run('ditto', '-c', '-k', '--keepParent', work/'new/Shurongo.app', archive)
        signer.communicate(str(archive)+'\n', timeout=10)
        assert signer.returncode == 0
    (work/'BETA.md').write_text('# Shurongo '+tag+'\n## What’s new\n- Fixture')
    run(sys.executable, '-I', Path('scripts/update_feed.py').resolve(), tag, 'updates.json', '--archive', archive, cwd=work)
    responses['/updates.json'] = (work/'updates.json').read_bytes()
    responses[path] = archive.read_bytes()
    responses[path+'.sig'] = Path(str(archive)+'.sig').read_bytes()
    threading.Thread(target=server.serve_forever, daemon=True).start()
    for kind in ['direct', 'cask']:
        requests.clear()
        app = work/kind/'Applications/Shurongo.app'
        shutil.copytree(work/'original/Shurongo.app', app)
        if kind == 'cask':
            link = work/kind/'Caskroom/shurongo/0.1.1-beta.13/Shurongo.app'
            link.parent.mkdir(parents=True)
            link.symlink_to(app)
        run(app/'Contents/MacOS/Shurongo', cwd=work)
        deadline = time.monotonic()+45
        while time.monotonic() < deadline:
            if (app.parent/'reopened').exists() and not list(app.parent.glob('.shurongo-*')):
                break
            time.sleep(.2)
        else:
            raise RuntimeError('Update did not finish and reopen')
        assert requests == ['/updates.json', path+'.sig', path], requests
        assert plistlib.loads((app/'Contents/Info.plist').read_bytes())['ShurongoReleaseTag'] == tag
        if kind == 'cask':
            assert link.is_symlink() and link.resolve() == app
        run('codesign', '--verify', '--strict', '--deep', app)
        print('PASS', kind, 'local feed, detached signature, package, app swap, signed helper and relaunch')
        time.sleep(1)
    server.shutdown()
