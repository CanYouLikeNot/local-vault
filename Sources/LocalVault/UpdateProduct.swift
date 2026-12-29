// Only the public verification key belongs in this repository.
let publicRelease = UpdateProduct(
  name: "Local Vault", repository: "local-vault", archivePrefix: "Local-Vault",
  bundleName: "Local Vault.app", executable: "LocalVault", identifier: "local.mac.LocalVault",
  publicKey: "JAi5Xt/p9K0a0LkRO5f9qjjBHz4CE2CCEpXJ7Xz8h5M=",
  busyMessage:
    "Finish sign-ins and transfers, eject temporary exports, stop Away mode and lock the editor first.",
  installAdvice:
    "Check your encrypted backup first. After restarting, unlock on this Mac to resume access.")
