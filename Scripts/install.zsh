#!/bin/zsh
# Fresh install only. Never remove, merge into or replace an existing app or skill.
set -euo pipefail
umask 077
cd "${0:A:h:h}"
src="$(cat .build/current-bundle)"
app="$HOME/Applications/Local Vault.app"
skill="$HOME/.agents/skills/local-vault"
bin="$app/Contents/MacOS/LocalVault"
[[ "$src" == "$PWD"/dist/build.*/"Local Vault.app" ]] || { print 'Unexpected bundle path'; exit 2; }
[[ -d "$src" && ! -L "$src" ]] || exit 3
/usr/bin/codesign --verify --deep --strict "$src"
if [[ -e "$app" || -L "$app" || -e "$skill" || -L "$skill" ]]; then
    print 'An app or skill already exists. No overwrite attempted.'
    exit 4
fi
codexcli="$(command -v codex)"
[[ -n "$codexcli" ]] || {print 'Missing Codex CLI';exit 5;}
if "$codexcli" mcp get local-vault --json >/dev/null 2>&1; then
    print 'A local-vault MCP entry already exists. Nothing changed.'
    exit 6
fi
mkdir -p "$HOME/Applications" "$HOME/.agents/skills"
mkdir -m 700 "$app"
ditto "$src" "$app"
/usr/bin/codesign --verify --strict --deep --verbose=1 "$app"
mkdir -m 700 "$skill"
/usr/bin/install -m 600 Integration/local-vault/SKILL.md "$skill/SKILL.md"
python3 - "$codexcli" "$bin" <<'PY'
import json,os,sys,pathlib,subprocess,tomllib
cli,binary=sys.argv[1:]
file=pathlib.Path(os.environ.get("CODEX_HOME",str(pathlib.Path.home()/'.codex')))/"config.toml"
# Append only the named server. The CLI's add command can normalise unrelated sections.
import fcntl,stat
file.parent.mkdir(mode=0o700,parents=True,exist_ok=True)
fd=os.open(file,os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW|os.O_APPEND,0o600)
with os.fdopen(fd,'a+b') as stream:
    fcntl.flock(stream,fcntl.LOCK_EX)
    info=os.fstat(stream.fileno())
    assert stat.S_ISREG(info.st_mode) and info.st_uid==os.getuid()
    stream.seek(0);prior=stream.read()
    old=tomllib.loads(prior.decode())
    if 'local-vault' in old.get('mcp_servers',{}):raise SystemExit("An existing local-vault entry needs review.")
    section=('\n\n[mcp_servers.local-vault]\ncommand = '+json.dumps(binary,ensure_ascii=False)+'\nargs = ["--mcp"]\n').encode()
    proposed=tomllib.loads((prior+section).decode())
    proposed['mcp_servers'].pop('local-vault')
    if not proposed.get('mcp_servers') and 'mcp_servers' not in old:proposed.pop('mcp_servers',None)
    assert proposed==old
    if not os.path.samestat(file.stat(),info) or file.read_bytes()!=prior:raise SystemExit("Configuration changed. Retry after reviewing it.")
    stream.write(section);stream.flush();os.fsync(stream.fileno())
    if file.read_bytes()!=prior+section:raise SystemExit("Check concurrent configuration changes.")
print('MCP added. Prior configuration preserved byte for byte.')
a=json.loads(subprocess.check_output([cli,'mcp','get','local-vault','--json'],stderr=subprocess.DEVNULL))
assert a.get('enabled') and a['transport']['command']==binary and a['transport']['args']==['--mcp']
print('Codex entry enabled. Absolute stdio command and arguments verified.')
PY
cmp -s "$skill/SKILL.md" Integration/local-vault/SKILL.md
print "Installed $app and local-vault user skill."
