import CryptoKit
import Foundation

struct UpdateProduct: Sendable {
  let name, repository, archivePrefix, bundleName, executable, identifier, publicKey: String
  let busyMessage, installAdvice: String
  var base: String { "https://github.com/CanYouLikeNot/\(repository)/releases" }
  var feedName: String { "\(repository)-updates.json" }
  var feed: URL { URL(string: "\(base)/latest/download/\(feedName)")! }
  func filename(_ version: String) -> String { "\(archivePrefix)-\(version)-mac-arm64.zip" }
  func archive(_ offer: UpdateOffer) -> URL {
    URL(string: "\(base)/download/v\(offer.version)/\(filename(offer.version))")!
  }
}

enum UpdateFailure: Error, LocalizedError {
  case signature, metadata, archive, incompatible, network, target, package, stage, launch
  var errorDescription: String? {
    switch self {
    case .signature: return "The release signature could not be verified."
    case .metadata: return "The release details are missing, invalid or for a different app."
    case .archive: return "The download does not match the signed size and checksum."
    case .incompatible: return "The update requires a newer version of macOS."
    case .network:
      return "GitHub could not deliver this update. Check your connection and try again."
    case .target: return "Use the original app name in a writable Applications folder on this Mac."
    case .package: return "The new app did not pass the macOS code and bundle checks."
    case .stage: return "The update could not be prepared. Check the disk space and permissions."
    case .launch: return "macOS could not reopen the app."
    }
  }
}

// No pre-release channel, free-form URLs or build metadata in public updates.
struct UpdateVersion: Comparable, Sendable {
  let parts: [Int]
  init(_ value: String, count: ClosedRange<Int> = 3...3) throws {
    let fields = value.split(separator: ".", omittingEmptySubsequences: false)
    guard count.contains(fields.count) else { throw UpdateFailure.metadata }
    parts = try fields.map { field in
      guard field.utf8.count <= 8, let number = Int(field), number >= 0, String(number) == field
      else { throw UpdateFailure.metadata }
      return number
    }
  }
  static func < (lhs: Self, rhs: Self) -> Bool { lhs.parts.lexicographicallyPrecedes(rhs.parts) }
}

struct UpdateEnvelope: Codable {
  let payload, signature: String
}

struct UpdateOffer: Codable, Sendable {
  static let feedLimit = 65536
  static let archiveLimit = 160 * 1024 * 1024
  let schema: Int
  let identifier, version, build, minimumSystem, architecture, filename: String
  let bytes: Int
  let sha256, notes: String

  static func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  // Only the envelope is decoded before CryptoKit verifies the exact payload bytes.
  static func verified(_ data: Data, for product: UpdateProduct) throws -> Self {
    guard data.count <= feedLimit,
      let envelope = try? JSONDecoder().decode(UpdateEnvelope.self, from: data),
      let raw = Data(base64Encoded: product.publicKey),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
      let signature = Data(base64Encoded: envelope.signature),
      key.isValidSignature(signature, for: Data(envelope.payload.utf8))
    else { throw UpdateFailure.signature }
    guard let value = try? JSONDecoder().decode(Self.self, from: Data(envelope.payload.utf8)),
      value.schema == 1, value.identifier == product.identifier, value.architecture == "arm64",
      value.filename == product.filename(value.version), (1...archiveLimit).contains(value.bytes),
      value.sha256.utf8.count == 64,
      value.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
      (1...3000).contains(value.notes.utf8.count),
      !value.notes.unicodeScalars.contains(where: {
        $0 != "\n" && CharacterSet.controlCharacters.contains($0)
      })
    else { throw UpdateFailure.metadata }
    _ = try UpdateVersion(value.version)
    _ = try UpdateVersion(value.build, count: 1...3)
    _ = try UpdateVersion(value.minimumSystem, count: 2...3)
    return value
  }

  func isNewer(version current: String, build currentBuild: String) throws -> Bool {
    let nextVersion = try UpdateVersion(version)
    let nextBuild = try UpdateVersion(build, count: 1...3)
    let runningVersion = try UpdateVersion(current)
    let runningBuild = try UpdateVersion(currentBuild, count: 1...3)
    guard nextVersion > runningVersion else { return false }
    guard nextBuild > runningBuild else { throw UpdateFailure.metadata }
    let os = try UpdateVersion(minimumSystem, count: 2...3).parts
    guard
      ProcessInfo.processInfo.isOperatingSystemAtLeast(
        .init(majorVersion: os[0], minorVersion: os[1], patchVersion: os.count > 2 ? os[2] : 0))
    else { throw UpdateFailure.incompatible }
    return true
  }

  func verifyArchive(_ data: Data) throws {
    guard data.count == bytes, Self.digest(data) == sha256 else { throw UpdateFailure.archive }
  }
}
