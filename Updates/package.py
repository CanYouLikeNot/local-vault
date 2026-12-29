#!/usr/bin/env python3
"""Create a Mac release archive without Finder metadata, source paths or local state."""
import hashlib
import os
import plistlib
import re
import stat
import subprocess
import sys
import time
import zipfile
from pathlib import Path

os.umask(0o077)
root = Path(__file__).resolve().parents[1]
app, out = [Path(arg).resolve(strict=True) for arg in sys.argv[1:]]
if root == out or root in out.parents or not out.is_dir() or app.suffix != ".app":
    raise SystemExit("Choose the built app and an empty output folder outside the checkout.")
if any(out.iterdir()):
    raise SystemExit("Use a new, empty output folder.")
contents = app / "Contents"
info = plistlib.loads((contents / "Info.plist").read_bytes())
version = info["CFBundleShortVersionString"]
names = {"Local Vault.app": "Local-Vault"}
if app.name not in names or not re.fullmatch(r"\d+\.\d+\.\d+", version):
    raise SystemExit("Unexpected release name or version.")
if "/tree/v" + version + "\n" not in (root / "NOTICE.txt").read_text():
    raise SystemExit("Update the source reference in NOTICE.txt before signing.")
subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", app], check=True)
for exe in (contents / "MacOS" / info["CFBundleExecutable"], contents / "Helpers/ApplyUpdate"):
    if b"/Users/" in exe.read_bytes():
        raise SystemExit("Remove private source paths before publishing.")
archive = out / f"{names[app.name]}-{version}-mac-arm64.zip"
private = re.compile(
    r"(^|/)(\.env(\..*)?|\.git|\.DS_Store|\.npmrc|\.ssh|Cookies|Local State|"
    r"Login Data|History|credentials|profiles?|backups?)(/|$)|"
    r"\.(lvault|lvbackup|p12|pem|key|p8|keychain-db|log|db|sqlite\w*|csv|zip|har)$", re.I)
timestamp = time.gmtime()[:3] + (0, 0, 0)
with zipfile.ZipFile(archive, "x") as output:
    for file in sorted(app.rglob("*")) + [root / "LICENSE", root / "NOTICE.txt"]:
        name = file.name if file.parent == root else str(file.relative_to(app.parent))
        if private.search(name) or re.search(r"[\x00-\x1f\\:]", name):
            raise SystemExit("Review unexpected files in the build.")
        if file.is_symlink():
            if (name != "Local Vault.app/Contents/Resources/Browser/node_modules/.bin/playwright-core"
                    or os.readlink(file) != "../playwright-core/cli.js"
                    or app not in file.resolve(strict=True).parents):
                raise SystemExit("Unexpected link in the app.")
            data = os.fsencode(os.readlink(file))
            mode = stat.S_IFLNK | 0o777
        elif file.is_dir():
            continue
        elif file.is_file():
            data = file.read_bytes()
            mode = stat.S_IFREG | (0o755 if file.stat().st_mode & 0o111 else 0o644)
        else:
            raise SystemExit("Unexpected file type.")
        if os.fsencode(Path.home()) in data:
            raise SystemExit("Personal home directory stored in a build file.")
        item = zipfile.ZipInfo(name, timestamp)
        item.create_system = 3
        item.external_attr = mode << 16
        output.writestr(item, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=6)
digest = hashlib.sha256(archive.read_bytes()).hexdigest()
(out / (archive.name + ".sha256")).write_text(f"{digest}  {archive.name}\n")
print("Packaged", archive.name)
