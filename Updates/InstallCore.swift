import Darwin
import Foundation

// The caller supplies an already-validated location. No shell or elevated privileges.
struct InstallPlan {
  let product: UpdateProduct
  let current: UpdateBundle
  let session: URL

  struct Prepared {
    let replacement: UpdateBundle
    let offer: UpdateOffer
  }

  func prepare() throws -> Prepared {
    let envelope = try UpdateStorage.read(
      session.appendingPathComponent("manifest.json"), limit: UpdateOffer.feedLimit)
    let offer = try UpdateOffer.verified(envelope, for: product)
    guard try offer.isNewer(version: current.version, build: current.build) else {
      throw UpdateFailure.metadata
    }
    let file = session.appendingPathComponent("download.zip")
    let data = try UpdateStorage.read(file, limit: offer.bytes)
    try offer.verifyArchive(data)

    // Extract only the exact authenticated bytes, in a fresh owner-only directory.
    let verified = session.appendingPathComponent("verified.zip")
    try data.write(to: verified, options: .withoutOverwriting)
    defer { try? FileManager.default.removeItem(at: verified) }
    let previous = session.appendingPathComponent("Previous", isDirectory: true)
    guard mkdir(previous.path, 0o700) == 0 else { throw UpdateFailure.stage }
    let unzip = Process()
    unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    unzip.arguments = ["-x", "-k", verified.path, previous.path]
    unzip.environment = ["PATH": "/usr/bin:/bin", "LANG": "en_GB.UTF-8"]
    unzip.standardInput = FileHandle.nullDevice
    unzip.standardOutput = FileHandle.nullDevice
    unzip.standardError = FileHandle.nullDevice
    try unzip.run()
    unzip.waitUntilExit()
    guard unzip.terminationStatus == 0,
      try Set(FileManager.default.contentsOfDirectory(atPath: previous.path))
        == Set([product.bundleName, "LICENSE", "NOTICE.txt"])
    else { throw UpdateFailure.package }
    let candidate = previous.appendingPathComponent(product.bundleName, isDirectory: true)
    let app = try UpdateBundle(candidate, product: product, replacing: current)
    try app.requireMatch(offer)
    return Prepared(replacement: app, offer: offer)
  }

  private func exchange(_ other: URL) throws {
    // The same-volume swap is atomic. Never delete the original to make space.
    guard renamex_np(current.path.path, other.path, UInt32(RENAME_SWAP)) == 0
    else { throw UpdateFailure.stage }
  }

  func install(_ prepared: Prepared, launch: (URL) throws -> Void) throws {
    let replacement = prepared.replacement
    guard try UpdateBundle(current.path, product: product).codeHash == current.codeHash,
      try UpdateBundle(replacement.path, product: product, replacing: current).codeHash
        == replacement.codeHash
    else { throw UpdateFailure.package }
    try exchange(replacement.path)
    do {
      let installed = try UpdateBundle(current.path, product: product, replacing: current)
      guard installed.codeHash == replacement.codeHash else { throw UpdateFailure.package }
      try installed.requireMatch(prepared.offer)
      try launch(current.path)
    } catch {
      // Refuse to exchange an unexpected backup if anything changed during launch.
      guard try UpdateBundle(replacement.path, product: product).codeHash == current.codeHash
      else { throw UpdateFailure.package }
      try exchange(replacement.path)
      throw error
    }
  }

  func originalIsPresent() -> Bool {
    (try? UpdateBundle(current.path, product: product).codeHash) == current.codeHash
  }
}
