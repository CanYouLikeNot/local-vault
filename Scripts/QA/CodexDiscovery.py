"""Observe the installed Local Vault tools with an isolated Codex app server.

Uses the CLI's discovery API only. No thread, chat, model call, tool invocation
or account sign-in is requested. Never print raw configuration or tool output.
"""
import asyncio
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

SERVER = 'local-vault'
TOOLS = {'start_login', 'login_status', 'session_view', 'session_action', 'end_session'}
APP = Path.home() / 'Applications/Local Vault.app'
BIN = APP / 'Contents/MacOS/LocalVault'


async def discover(cli, folder):
    config = folder / 'config.toml'
    config.write_text(
        '[analytics]\nenabled = false\n\n[mcp_servers.local-vault]\n'
        f'command = {json.dumps(str(BIN), ensure_ascii=False)}\nargs = ["--mcp"]\n'
    )
    environment = dict(HOME=str(folder), CODEX_HOME=str(folder), PATH=os.environ['PATH'],
                       TMPDIR=str(folder), LANG='en_GB.UTF-8')
    process = await asyncio.create_subprocess_exec(
        cli, 'app-server', '--stdio', env=environment, cwd=folder, stdin=asyncio.subprocess.PIPE,
        stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL, limit=1024*1024
    )

    async def rpc(method, params, sequence=None):
        message = {'method': method, 'params': params}
        if sequence is not None:
            message['id'] = sequence
        process.stdin.write(json.dumps(message).encode() + b'\n')
        await process.stdin.drain()
        if sequence is None:
            return
        while line := await process.stdout.readline():
            item = json.loads(line)
            if item.get('id') == sequence:
                if 'error' in item:
                    raise RuntimeError('Discovery call failed at ' + method)
                return item['result']
        raise RuntimeError('Closed before ' + method)

    try:
        async with asyncio.timeout(30):
            await rpc('initialize', {'clientInfo': {'name': 'local_vault_check', 'version': '1'}}, 1)
            await rpc('initialized', {})
            listing = await rpc('mcpServerStatus/list', {'serverName': SERVER}, 2)
            matches = [server for server in listing['data'] if server['name'] == SERVER]
            if (len(matches) != 1 or matches[0].get('toolsError') or
                    set(matches[0]['tools']) != TOOLS or matches[0]['resources'] or matches[0]['resourceTemplates']):
                raise RuntimeError('Unexpected server inventory')
            print('Codex app-server discovered the five intended tools. No resources or templates.')
    finally:
        process.stdin.close()
        try:
            await asyncio.wait_for(process.wait(), 5)
        except TimeoutError:
            process.terminate()
            await process.wait()


def main():
    os.umask(0o077)
    cli = shutil.which('codex')
    if not cli:
        raise SystemExit('Codex CLI missing')
    subprocess.run(['/usr/bin/codesign', '--verify', '--deep', '--strict', str(APP)], check=True)
    actual = json.loads(subprocess.check_output([cli, 'mcp', 'get', SERVER, '--json'], stderr=subprocess.DEVNULL))
    transport = actual['transport']
    if (not actual.get('enabled') or transport.get('command') != str(BIN) or
            transport.get('args') != ['--mcp'] or transport.get('env') or transport.get('env_vars')):
        raise SystemExit('Installed Local Vault command does not match')
    print('Installed stdio command enabled. Starting an isolated discovery check.')
    with tempfile.TemporaryDirectory(prefix='lv-check-') as path:
        asyncio.run(discover(cli, Path(path)))


if __name__ == '__main__':
    main()
