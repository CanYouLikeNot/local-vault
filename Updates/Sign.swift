import CryptoKit
import Darwin
import Foundation

@main enum Sign {
  private static func releaseKey() throws -> Curve25519.Signing.PrivateKey {
    guard let path = ProcessInfo.processInfo.environment["UPDATE_SIGNING_KEY"], path.hasPrefix("/")
    else { throw UpdateFailure.signature }
    let url = URL(fileURLWithPath: path)
    var state = stat()
    let checkout = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
      .resolvingSymlinksInPath()
    guard url.resolvingSymlinksInPath().path == path, !path.hasPrefix(checkout.path + "/"),
      lstat(path, &state) == 0, state.st_nlink == 1, state.st_mode & S_IFMT == S_IFREG,
      state.st_mode & 0o777 == 0o600, state.st_uid == geteuid()
    else { throw UpdateFailure.signature }
    let key = try Curve25519.Signing.PrivateKey(
      rawRepresentation: UpdateStorage.read(url, limit: 32))
    guard key.publicKey.rawRepresentation.base64EncodedString() == publicRelease.publicKey
    else { throw UpdateFailure.signature }
    return key
  }

  static func sign() throws {
    let args = CommandLine.arguments.dropFirst().map {
      URL(fileURLWithPath: $0).resolvingSymlinksInPath()
    }
    guard args.count == 4 else { throw UpdateFailure.metadata }
    let app = try UpdateBundle(args[0], product: publicRelease)
    guard app.hardened,
      FileManager.default.isExecutableFile(
        atPath: app.path.appendingPathComponent("Contents/Helpers/ApplyUpdate").path)
    else { throw UpdateFailure.package }
    let filename = publicRelease.filename(app.version)
    let archive = args[1].appendingPathComponent(filename)
    let extracted = try UpdateBundle(
      args[3].appendingPathComponent(publicRelease.bundleName), product: publicRelease)
    guard app.codeHash == extracted.codeHash else { throw UpdateFailure.package }
    let notes = try String(contentsOf: args[2], encoding: .utf8).trimmingCharacters(
      in: .whitespacesAndNewlines)
    let bytes = try UpdateStorage.read(archive, limit: UpdateOffer.archiveLimit)
    let offer = UpdateOffer(
      schema: 1, identifier: publicRelease.identifier, version: app.version,
      build: app.build, minimumSystem: app.minimumSystem, architecture: "arm64", filename: filename,
      bytes: bytes.count, sha256: UpdateOffer.digest(bytes), notes: notes)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let payload = try encoder.encode(offer)
    let key = try releaseKey()
    let envelope = UpdateEnvelope(
      payload: String(decoding: payload, as: UTF8.self),
      signature: try key.signature(for: payload).base64EncodedString())
    let signed = try encoder.encode(envelope)
    let verified = try UpdateOffer.verified(signed, for: publicRelease)
    try verified.verifyArchive(bytes)
    try extracted.requireMatch(verified)
    try signed.write(
      to: args[1].appendingPathComponent(publicRelease.feedName), options: .withoutOverwriting)
    print("Signed and verified \(publicRelease.name) \(app.version) for Apple silicon")
  }

  static func main() {
    do { try sign() } catch {
      FileHandle.standardError.write(
        Data("Signing stopped. Check the app, key, notes and output folder.\n".utf8))
      exit(1)
    }
  }
}
