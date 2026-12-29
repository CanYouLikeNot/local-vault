# Reporting a security concern

Use **Security → Report a vulnerability** on GitHub for private reports. Include the app version, macOS version, expected behaviour and a minimal example using fictional data. Never include a password, recovery key, active link, login code, cookie, password export, vault file or real browser session.

For [app update](Updates/README.md) reports include the public release tag and the step that failed. Use the [private reporting form](https://github.com/CanYouLikeNot/local-vault/security/advisories/new). Omit signed download URLs and any private application files.

Local Vault is experimental. Anyone using the same Mac account and any agent with an approved session may be able to access sensitive information. Review the [security boundaries](Docs/Engineering.md) before use. Keep independent recovery methods for every account.

## What an approval permits

The Mac and paired phone limit which account and site can be used. The approved task is a description for the owner. A site may still present other actions, disclose personal information to the agent or retain a remote session. Ending access closes the isolated browser. Actions already completed on the site can persist. Use the fictional practice workflow first and keep separate confirmation for consequential steps.

The public build has had internal engineering checks with synthetic data. Independent human review, recovery on a separate Mac and the paired-device journey on real hardware remain important before relying on it for sensitive accounts.
