# Build and connect Local Vault

Use an Apple silicon Mac with macOS 14 or later, the Swift toolchain supplied by Xcode, Node 26, npm and Google Chrome. Install Python 3.11 or newer if using the optional setup script.

## Signed desktop updates

See [release verification, signing and rollback](../Updates/README.md). Run `bash Updates/test.sh` after packaging the app.

## Run the tests and build

From a fresh checkout, run the following commands. They use synthetic test data. Never put a real vault, recovery key, password export or browser profile in this directory.

```sh
npm --prefix Browser ci --ignore-scripts
swift test
npm --prefix Browser test
zsh Scripts/build.zsh
node Scripts/worker-smoke.mjs "$(cat .build/current-bundle)"
```

The build verifies the pinned Node archive, packages the Mac app under `dist` and checks its ad hoc signature. The last command runs a fictional invoice in a disposable Chrome session.

## Connect Codex

For a downloaded app in your personal Applications folder, quit any previous version, open the new app and use this command if you do not already have a local-vault entry.

```sh
codex mcp add local-vault -- "$HOME/Applications/Local Vault.app/Contents/MacOS/LocalVault" --mcp
```

Start a fresh Codex session. If you installed in the system Applications folder, use `/Applications/Local Vault.app/Contents/MacOS/LocalVault` instead. The optional [agent instructions](../Integration/local-vault/SKILL.md) describe how to request and end a session.

For a fresh install from source, `zsh Scripts/install.zsh` installs the built app, skill and Codex configuration together. It refuses to overwrite an existing installation. Use only one installation route.

## Before using a real account

- [ ] Verify a Mac authentication prompt and cancel a request.
- [ ] Run the [practice workflow](../README.md#first-use) and check the session ends.
- [ ] If using a phone, verify pairing on both devices. Test refusal and approval separately.
- [ ] Make an encrypted backup and store the recovery key separately. Test recovery before relying on the vault.

Read the [threat model](Engineering.md) and [migration notes](Migration.md) before importing passwords.
