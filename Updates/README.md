# Updating Local Vault

## Choose when to update

1. Download the [public Apple silicon build](https://github.com/CanYouLikeNot/local-vault/releases/latest) once. Version 0.3.3 is the first with this updater. Keep **Local Vault.app** in **Applications** or **~/Applications**. The app and folder must be writable by your Mac account.
2. Check your encrypted backup and secure its recovery key separately. End sign-ins, finish transfers, eject temporary exports, stop Away mode and lock the editor. Unlock once on this Mac after restarting.
3. Select **Local Vault → Check for Updates…**. The optional **Check for Updates Automatically** setting checks at most once a day while the desktop app is active and idle. Turn it off in the same menu.
4. Read the version, download size and signed notes. Choose **Download** to fetch the complete app. Choose **Install and Restart** to approve replacement. Cancelling leaves your current app in place.

The app does not request an administrator password or change macOS security settings. Community releases use ad hoc Mac code signatures. Apple has not notarised them. macOS may prevent the first launch. You can also [build from source](../Docs/Verification.md).

## Privacy and verification

With automatic checking off, the updater only contacts GitHub when you request a check. GitHub and its download service receive normal network information such as your IP address and the requested project or file. Checks use a temporary session without stored credentials or cookies. The updater sends no account records, catalogue entries, local paths, or device identifier. It does not run as a background service or through an agent tool.

The [app-specific public key](../Sources/LocalVault/UpdateProduct.swift) authenticates the exact release details using Ed25519 through Apple CryptoKit. The app verifies the product, Apple silicon target, minimum macOS version, increasing version and build, expected filename, size and SHA-256 digest. Only approved GitHub HTTPS hosts are accepted. The installer checks the signed data again after a normal quit, verifies both Mac app bundles and swaps them on the same volume. It preserves the hardened runtime and checks the previous designated code requirement when the old app has a signing identity.

That trust starts with the public key in your installed copy. A checksum downloaded alongside the ZIP can detect a damaged file. Independent verification of the very first download requires a trusted copy of the key or source.

## Recovery

A failed check, download or cancelled quit leaves the installed app in place. The installer attempts to swap back if the new bundle fails verification or macOS immediately refuses the launch request. It cannot detect an app crashing after macOS accepts the launch.

In Finder, use **Go → Go to Folder…** and enter `~/Library/Application Support/CanYouLikeNot Updates/local-vault/`. Open the relevant update folder, then **Previous**. Each successful update retains the previous application. Quit the app before restoring a compatible copy to the original location. Keep the new app separately while you check the restored version. These copies contain only the application. Keep the encrypted vault backup separate. Never delete a vault to test an app update or open newer vault data with an incompatible release.

You can remove obsolete copies after checking that the new version works. If the app is on another volume, has been renamed, or is read-only, install the official ZIP manually.

## Check a build

Start with the [build instructions](../Docs/Verification.md). The offline check uses an ephemeral signing key and a disposable app. It verifies rejection of incorrect keys, invalid metadata, damaged archives and incompatible versions. It also verifies rollback after a simulated failed launch, successful atomic replacement and a private named pasteboard. It never opens your installed app.

```sh
bash Updates/test.sh
```

After publication, `bash Updates/test.sh --live` downloads and verifies the latest public feed and ZIP against the version you built. It performs no installation.

## Publish a release

- Increase the app version and build number, update the download filename and set the source tag in `NOTICE.txt`. Review the diff and run the application tests. Build a clean copy. Verify that the package contains only app files, dependencies and notices.
- Write short plain-text release notes, up to 3,000 UTF-8 bytes. Choose an empty folder outside the checkout. The release key is a 32-byte raw CryptoKit Ed25519 private key, owned by the signer with mode `0600`. Keep it outside the checkout, release folder and CI. Save a separate encrypted backup. Never pass the key contents on the command line.
- Run the command below from a trusted checkout on the release Mac. The script takes a path to the key, checks that its public key matches, builds and extracts the ZIP, checks the app and writes a signed feed. It does not publish anything.

```sh
UPDATE_SIGNING_KEY="/private/path/release-ed25519.key" \
  sh Updates/release.sh "$(cat .build/current-bundle)" "/private/path/empty-folder" "/private/path/notes.txt"
```

Create a draft GitHub release at the reviewed commit with a `v` prefix on the version. Attach the ZIP, its `.sha256` file and `local-vault-updates.json` together. Verify the assets, publish the release as latest and run the live check. Keep previous tags and downloads intact.

If the signing key is lost or suspected of compromise, stop publishing updates and arrange a verified manual installation with a new public key. Changing the key in a feed cannot replace the key in an installed app.
