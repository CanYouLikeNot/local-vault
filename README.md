<img align="right" src="Docs/icon.png" width="96" alt="Local Vault icon">

# Local Vault

**Approve an AI agent’s website sign-in from your Mac or iPhone.** Choose an account privately, review the website and task, then approve one session. The agent can work in the signed-in browser without a general password lookup tool.

**[Download Local Vault for Apple silicon](https://github.com/CanYouLikeNot/local-vault/releases/latest)** · [Build and connect Codex](Docs/Verification.md) · [How it works](Docs/Engineering.md) · [Security policy](SECURITY.md)

**Experimental release.** Try the offline practice invoice first. Keep your existing password manager and recovery methods. A signed-in browser can read sensitive pages and perform actions as you. The agent may receive private page text. The task description cannot enforce which actions it takes on the approved site. Review each request and require separate confirmation before consequential actions. This project has not had an external security audit.

![Local Vault showing a fictional account for Orchard Books](Docs/library.png)

## Install on your Mac

Download **Local-Vault-0.3.3-mac-arm64.zip**, unzip it and move **Local Vault.app** to your Applications folder. The app starts without sample credentials or a preconfigured vault. The picture above uses fictional accounts.

Use an Apple silicon Mac with macOS 14 or later and Google Chrome. The ZIP includes Node. Optional iPhone approval uses Tailscale and Safari. For Codex, follow the [connection guide](Docs/Verification.md) before requesting a sign-in.

The community build is ad hoc signed and has no Apple notarisation. macOS may block it. You can [build from source](Docs/Verification.md). Existing users should check their encrypted backups before updating.

## Updating Local Vault

**Coming from the public 0.3.0 release?** Check your encrypted backup, quit the previous version and install this ZIP once. Keep the name **Local Vault.app**. If you use a separate development build, follow its own upgrade instructions.

From 0.3.3, finish any sign-in or transfer, eject temporary exports, stop Away mode and lock the editor. Choose **Local Vault → Check for Updates…** or enable **Check for Updates Automatically** for a daily check when the app is active and idle. Checks are opt-in. You choose when to download and restart. Unlock on the Mac afterwards.

[Update privacy, verification and recovery](Updates/README.md)

## Approve from a Codex chat

After pairing, open **Settings → Ask on my iPhone**. Choose **Include … logins** and confirm the scope using the Mac prompt. This includes the current supported HTTPS logins, even when you saved different versions. It does not include archived or excluded records. If a login has no suitable address, use **Needs a website → Edit** and supply the known sign-in URL. Never guess the destination. Unsupported app logins can stay private.

1. Give Codex the task and the exact sign-in website. Leave the account alias out so you can choose the version privately. Codex cannot list the accounts.
2. Open **Review sign-in on iPhone** from that chat in the regular browser you paired. If the chat preview shows **Unavailable here**, open the same link in the paired browser while it is still valid.
3. Compare the full website, task, account and factors. The iPhone label matches the one on the Mac, for example **Apple login 1** or **Google login 2**. If you cannot identify the right account, deny the request. Choose **Approve once** and complete device verification. The private phone page handles any further supported prompts.
4. Ask Codex to end the session after the task. **Stop session** also revokes further access. A chat reply by itself cannot approve a sign-in.

Copy Password marks the clipboard item as sensitive and local to this Mac. The app clears its own copy after 20 seconds or on lock. Local clipboard managers can retain copies.

The editor may lock after five minutes. Away mode still handles paired phone approvals while the app and private connection are running. After a restart, sleep, account switch or quit, unlock once on the Mac. Imported sign-in URLs used with this option have any query and fragment removed for the request. A site may need a more suitable login page or a manual step. A request can be approved without guaranteeing the site will accept the saved credentials.

**Remove selection** disables these phone-only permissions and preserves individual site confirmations. You can remove a single login in **Edit**. A later bulk selection can include it again. Turn on **Never allow agents** and explicitly exclude a login to keep it out of bulk selections. Future imports and changed login details need a fresh selection. Recovery copies omit these permissions.

## First use

1. Open **~/Applications/Local Vault.app**. Choose **Create local vault**. Use only the macOS authentication prompt for Touch ID or your Mac password. The verification runs separately and can be cancelled. It expires in 90 seconds. Ignore unrelated password requests. Leave the vault empty during practice.
2. Connect both devices to Tailscale. [Public certificate logs](https://tailscale.com/docs/how-to/set-up-https-certificates) can include your Mac’s full network name. Use a non-identifying device name before enabling HTTPS. The selected chat receives the hostname and temporary approval link. Keep both pairing and approval links private. In **Settings → Pair iPhone**, approve the Mac prompt. If your existing vault is locked, **Unlock and pair iPhone** requests both steps with one explicit Mac authentication. An existing pairing opens Settings instead of replacing the phone. Either scan the QR code or select **AirDrop to iPhone…** and choose only your own iPhone under **My Devices**. The link and QR expire together in three minutes. In normal Safari, tap **Pair this iPhone**, create the passkey and compare the six digits with your Mac. Confirm on the Mac only if they match. Never post the invitation or numbers in a chat or file. Cancel pairing if the wrong device was selected.
3. Check that **Away mode** is on. Leave the Mac awake, signed into your user account, connected and running Local Vault. Lock the editor with ⌘L. After sleep, switching users, quitting or restarting, unlock locally and check Away mode again.
4. Use **Copy prompt** on the empty vault screen and paste it in a fresh Codex chat connected to this Mac. Decline once, then send a fresh request to approve.

> Use Local Vault to find the latest practice invoice total. Ask for my approval, then end the session.

5. Open the private link on the paired iPhone. Check the practice site `demo.localvault.example`, account, factors and purpose. Tap **Approve once** and complete the device verification prompt. The demonstration page exists only inside its isolated offline Chrome session. Check that Codex actually used the tools and closed the session. The worked example totals **£39.40**.
6. Try declining a new request. Check that another browser cannot use the link. Repeat on mobile data with Tailscale connected and the Mac screen locked. **Stop session** should prevent further reads. The remote trial on a real iPhone remains an owner acceptance step.

## Add accounts privately

- Use **Add login** or ⌘N. Save the full sign-in page. Confirm the HTTPS site and choose an alias you would be comfortable seeing on your approval page. A short unique name works. Put MFA directions and notes on the second tab, never in an agent prompt.
- In Codex, give the task and the sign-in website. The MCP takes the exact origin only, with no trailing slash or path. The app uses the full saved URL. When multiple eligible accounts match, choose one privately. Disable an account by unchecking the destination, archiving it, or enabling **Never allow agents** in Settings and excluding it in Edit. Exclusions are off initially.
- For supported TOTP accounts you can explicitly enrol a private Base32 key. This version supports six digits, SHA-1 and a 30-second step. Co-locating both factors on the Mac reduces their independence. Do not paste an enrolment key into instructions or chat. Do not turn off the existing factor.
- For email, SMS, WhatsApp and external authenticator codes, use the private field on the phone or Mac where the site presents a supported challenge. OS suggestions depend on the device and service. The pilot has no mailbox or message-reading permission. For push prompts, check the site, approve in the provider app and choose **Check sign-in**. Opening nearby iPhone Mirroring requires separate local approval. Face ID and protected phone interactions remain with the owner.
- A human step triggers a reminder to Codex to check the provider’s official guidance for supported alternatives. It should offer guidance only. The integration never changes account security settings.

## Import safely

Use the official [Apple Passwords export](https://support.apple.com/en-gb/guide/passwords/mchl35b12625/mac) or [Google Password Manager export](https://support.google.com/chrome/answer/13068232?hl=en-GB). These files can expose all the passwords they contain. Export to an owner-controlled, unsynchronised location. Never attach the file to chat or Folio, open it as a spreadsheet or place it inside this project.

1. Choose **Import → Create folder** for an optional temporary encrypted disk image. It is for disposable exports only. Use **Copy path**, press ⇧⌘G in the save dialogue, paste the path and press Return. Give each profile a different name. Check Chrome’s download location before exporting.
2. Choose **Choose files…** or ⌘I. Select up to 16 exports together. The limits are 16 MiB per file, 32 MiB combined, 50,000 data rows and 128 columns. Use UTF-8 with a header row and comma, semicolon or tab separators. A recognised empty profile contributes no rows. Local files owned by this Mac user are required. Links and folders are rejected.
3. Review each file privately. **Check columns** sets the mapping for each export and resets earlier decisions. Separate authenticator keys stay out. Supported rows containing them are skipped by default. You may explicitly import just their login details. Passkeys, recovery fields and encrypted manager archives need separate handling.
4. Exact matches are skipped. Different account versions wait for a decision regardless of file order. Use the file selector and row numbers to check the source privately. **Keep … separately** selects every undecided version across the files as another private login. It leaves your existing choices in place. A replacement can overwrite existing notes. Optional site confirmation during import requires a fresh Mac check. Conflicts stay private on import. The confirmation includes filtered rows.
5. After saving, check the counts and a sample privately. **Undo import** is available only until the next vault change in this run. Keep the originals. Use **Import → Eject…** when finished. Confirming discards all temporary copies in the image. Check for copies saved elsewhere.


## Recovery, stop and limits

Each **Settings → Create backup** writes a separate encrypted file with its own random recovery key. Secure the matching key offline and away from the file. The backup includes stored passwords, notes and local TOTP secrets. Phone pairing, live grants, activity and destination confirmation do not travel. **Check backup…** privately tests the key and compares portable records with the open vault without writing anything. A full test restore still needs an empty installation. **Restore backup** is available on a new installation with no existing vault. Loss of the Mac without a usable backup and key may make its records unrecoverable. Never remove your original store to test a restore.

Stop a task from the phone, the Mac menu bar or **Sign-in requests**. ⇧⌘K stops current access. Locking the editor ends a local task. In Away mode, remote approval remains possible through a separate encrypted working set while the app runs. Stopping away access clears it until a later unlock. Disable Away mode in Settings for a persistent change. Remove a lost phone there. Closing the temporary browser does not invalidate sessions at the provider.

This pilot trusts the Mac, its logged-in user, the signed bundle and the approved website. A compromised Mac or hostile software with the same privileges can undermine these controls. The task text describes permission. The website can still grant wider powers. Read [the security and engineering notes](Docs/Engineering.md) before using real accounts. Preserve another password manager and obtain an independent security review.

## Licence

[GNU GPL version 3](LICENSE). See [third-party notices](NOTICE.txt).
