import Darwin
import Foundation
import Security

struct UpdateBundle {
  let path: URL
  let version, build, minimumSystem: String
  let codeHash: Data
  let designated: SecRequirement?
  let hardened: Bool

  // Read the on-disk plist directly. Bundle(url:) caches values across a replacement.
  init(_ url: URL, product: UpdateProduct, replacing original: UpdateBundle? = nil) throws {
    var code: SecStaticCode?
    var signingInfo: CFDictionary?
    let flags = SecCSFlags(
      rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
    guard url.lastPathComponent == product.bundleName, url.isFileURL,
      url.resolvingSymlinksInPath().path == url.standardizedFileURL.path,
      SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
      SecStaticCodeCheckValidity(code, flags, original?.designated) == errSecSuccess,
      SecCodeCopySigningInformation(
        code, SecCSFlags(rawValue: kSecCSSigningInformation), &signingInfo) == errSecSuccess,
      let signature = signingInfo as? [String: Any],
      let hash = signature[kSecCodeInfoUnique as String] as? Data,
      let options = signature[kSecCodeInfoFlags as String] as? UInt32,
      signature[kSecCodeInfoIdentifier as String] as? String == product.identifier,
      let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
      let info = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any],
      info["CFBundlePackageType"] as? String == "APPL",
      info["CFBundleIdentifier"] as? String == product.identifier,
      info["CFBundleExecutable"] as? String == product.executable,
      let version = info["CFBundleShortVersionString"] as? String,
      let build = info["CFBundleVersion"] as? String,
      let minimum = info["LSMinimumSystemVersion"] as? String
    else { throw UpdateFailure.package }
    var requirement: SecRequirement?
    if options & SecCodeSignatureFlags.adhoc.rawValue == 0 {
      guard SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess,
        requirement != nil
      else { throw UpdateFailure.package }
    }
    designated = requirement
    hardened = options & SecCodeSignatureFlags.runtime.rawValue != 0
    if original?.hardened == true && !hardened { throw UpdateFailure.package }
    self.path = url
    self.version = version
    self.build = build
    minimumSystem = minimum
    codeHash = hash
  }

  func requireMatch(_ offer: UpdateOffer) throws {
    guard version == offer.version, build == offer.build, minimumSystem == offer.minimumSystem
    else { throw UpdateFailure.package }
  }
}

enum UpdateStorage {
  static func validateTarget(_ url: URL, product: UpdateProduct) throws {
    let manager = FileManager.default
    let parent = url.deletingLastPathComponent()
    var info = stat()
    let locations = [
      "/Applications",
      manager.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path,
    ]
    guard geteuid() != 0, url.isFileURL, url.lastPathComponent == product.bundleName,
      locations.contains(parent.path), url.resolvingSymlinksInPath().path == url.path,
      lstat(url.path, &info) == 0, info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFDIR,
      manager.isWritableFile(atPath: parent.path), manager.isWritableFile(atPath: url.path)
    else { throw UpdateFailure.target }
  }

  static func workspace(_ session: UUID, product: UpdateProduct, create: Bool) throws -> URL {
    let manager = FileManager.default
    var url = try manager.url(
      for: .applicationSupportDirectory, in: .userDomainMask,
      appropriateFor: nil, create: create
    ).resolvingSymlinksInPath()
    for name in ["CanYouLikeNot Updates", product.repository, session.uuidString] {
      url = url.appendingPathComponent(name, isDirectory: true)
      if create && mkdir(url.path, 0o700) != 0 && (errno != EEXIST || name == session.uuidString) {
        throw UpdateFailure.stage
      }
      var state = stat()
      guard lstat(url.path, &state) == 0, state.st_mode & S_IFMT == S_IFDIR,
        state.st_uid == geteuid(), state.st_mode & 0o077 == 0
      else { throw UpdateFailure.stage }
    }
    return url
  }

  static func read(_ url: URL, limit: Int) throws -> Data {
    let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    guard descriptor >= 0 else { throw UpdateFailure.stage }
    let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    defer { try? file.close() }
    var state = stat()
    guard fstat(descriptor, &state) == 0, state.st_mode & S_IFMT == S_IFREG,
      state.st_uid == geteuid(), state.st_size > 0, state.st_size <= limit,
      let bytes = try file.read(upToCount: limit + 1), bytes.count == state.st_size
    else { throw UpdateFailure.stage }
    return bytes
  }
}
