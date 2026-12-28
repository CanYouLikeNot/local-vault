"""Assemble a disposable, locally signed QA supervisor for the native practice exercise.

No live store, tailnet, production socket or owner authorisation is used.
Only the temporary bundle gets an isolated socket and loopback fixture transport.
"""
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
QA = ROOT / 'Scripts/QA'


def run(*args):
    subprocess.run(args,cwd=ROOT,check=True)


def inject(path, current, new):
    text = path.read_text()
    if text.count(current) != 1:
        raise SystemExit('QA isolation could not be established')
    path.write_text(text.replace(current,new))


def check(folder):
    release = Path((ROOT / '.build/current-bundle').read_text().strip()).resolve()
    if release.name != 'Local Vault.app' or release.parent.parent != ROOT/'dist':
        raise SystemExit('Build the local release first')
    run('codesign','--verify','--deep','--strict',release)
    run('swift','build','--target','VaultCore')
    output = Path(subprocess.check_output(['swift','build','--show-bin-path'],cwd=ROOT,text=True).strip())
    package = folder / 'PracticeFixture.app'
    body = package/'Contents'
    resources = body/'Resources/Browser'
    executable = body/'MacOS/PracticeFixture'
    executable.parent.mkdir(parents=True)
    (body/'Helpers').mkdir()
    run('ditto',release/'Contents/Helpers/node',body/'Helpers/node')
    run('ditto',release/'Contents/Resources/Browser',resources)
    # The copied service has no production socket path. The temporary directory is owner-only.
    inject(resources/'contract.mjs', "path.join(homedir(),'Library/Application Support/LocalVault/control-v1.sock')",
           json.dumps(str(folder/'qa.sock')))
    shutil.copyfile(QA/'fixture-portal.mjs',resources/'fixture-portal.mjs')
    inject(resources/'service.mjs','const c=new Coordinator(emit);',
           "import {fixturePortal} from './fixture-portal.mjs';\nconst c=new Coordinator(emit,undefined,fixturePortal);")
    plist = {'CFBundleExecutable':executable.name,'CFBundleIdentifier':'local.mac.LocalVault.Fixture',
             'CFBundleName':'Practice Fixture','CFBundlePackageType':'APPL','LSBackgroundOnly':True}
    (body/'Info.plist').write_bytes(plistlib.dumps(plist))
    source = ROOT/'Sources/LocalVault'
    # The app code is unchanged. This compiler entry point can create only a fresh in-memory practice model.
    run('swiftc','-parse-as-library','-I',output,output/'VaultCore.o',source/'Runtime.swift',
        source/'Model.swift',QA/'PracticeSupervisor.swift','-o',executable)
    run('codesign','--sign','-','--timestamp=none','--options','runtime',package)
    run('codesign','--verify','--deep','--strict',package)
    run('node','--no-warnings',ROOT/'Browser/test/native-practice.mjs',folder)


if __name__ == '__main__':
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix='lv-fixture-',dir='/private/tmp') as temporary:
        check(Path(temporary))
