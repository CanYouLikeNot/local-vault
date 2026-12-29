import AppKit
import CryptoKit
import Foundation

@main enum UpdateChecks {
  static func require(_ condition: Bool, _ note: String) throws {
    guard condition else {
      print("Failed check:", note)
      throw UpdateFailure.package
    }
  }

  static func rejects(_ note: String, _ body: () throws -> Void) throws {
    do { try body() } catch { return }
    try require(false, note)
  }

  static func run(_ executable: String, _ args: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = args
    try process.run()
    process.waitUntilExit()
    try require(process.terminationStatus == 0, "fixture creation")
  }

  // No installed app is opened. This disposable fixture has no access to app data.
  static func previous(_ url: URL, _ product: UpdateProduct) throws -> UpdateBundle {
    let body = url.appendingPathComponent("Contents")
    let folder = body.appendingPathComponent("MacOS")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let source = url.deletingLastPathComponent().appendingPathComponent("empty.c")
    try Data("int main(void) { return 0; }".utf8).write(to: source)
    try run(
      "/usr/bin/clang", [source.path, "-o", folder.appendingPathComponent(product.executable).path])
    let info = [
      "CFBundlePackageType": "APPL", "CFBundleExecutable": product.executable,
      "CFBundleIdentifier": product.identifier, "CFBundleShortVersionString": "0.0.1",
      "CFBundleVersion": "1", "LSMinimumSystemVersion": "14.0",
    ]
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
      .write(to: body.appendingPathComponent("Info.plist"))
    try run(
      "/usr/bin/codesign", ["--sign", "-", "--options", "runtime", "--timestamp=none", url.path])
    return try UpdateBundle(url, product: product)
  }

  @MainActor static func main() async throws {
    let p = publicRelease
    let appURL = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
    let app = try UpdateBundle(appURL, product: p)
    let temp = URL(fileURLWithPath: CommandLine.arguments[2]).resolvingSymlinksInPath()
    let checkLive = CommandLine.arguments.count == 4 && CommandLine.arguments[3] == "--live"
    if checkLive {
      let data = try await UpdateDownload.fetch(p)
      let latest = try UpdateOffer.verified(data, for: p)
      try app.requireMatch(latest)
      let binary = try await UpdateDownload.fetch(p, offer: latest)
      try latest.verifyArchive(binary)
      try require(try !latest.isNewer(version: app.version, build: app.build), "current release")
      print("Public feed, version, archive and signature verified for", p.name, latest.version)
      return
    }
    let key = Curve25519.Signing.PrivateKey()
    let test = UpdateProduct(
      name: p.name, repository: p.repository, archivePrefix: p.archivePrefix,
      bundleName: p.bundleName, executable: p.executable, identifier: p.identifier,
      publicKey: key.publicKey.rawRepresentation.base64EncodedString(), busyMessage: "",
      installAdvice: "")
    let url = temp.appendingPathComponent(p.bundleName)
    let old = try previous(url, test)
    let folder = temp.appendingPathComponent("session")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    let zip = temp.appendingPathComponent("assets").appendingPathComponent(p.filename(app.version))
    let raw = try Data(contentsOf: zip)
    let digest = UpdateOffer.digest(raw)
    let release = UpdateOffer(
      schema: 1, identifier: p.identifier, version: app.version, build: app.build,
      minimumSystem: app.minimumSystem, architecture: "arm64", filename: p.filename(app.version),
      bytes: raw.count, sha256: digest, notes: "A fictional release")
    let object =
      try JSONSerialization.jsonObject(with: JSONEncoder().encode(release)) as! [String: Any]
    func signed(_ changes: [String: Any] = [:]) throws -> Data {
      let payload = try JSONSerialization.data(
        withJSONObject: object.merging(changes) { _, new in new })
      return try JSONEncoder().encode(
        UpdateEnvelope(
          payload: String(decoding: payload, as: UTF8.self),
          signature: try key.signature(for: payload).base64EncodedString()))
    }
    let good = try signed()
    let offer = try UpdateOffer.verified(good, for: test)
    try require(try offer.isNewer(version: old.version, build: old.build), "newer version")
    try require(try !offer.isNewer(version: app.version, build: app.build), "same version")
    try require(try !offer.isNewer(version: "999.0.0", build: "999"), "downgrade")
    try rejects("build regression") {
      _ = try offer.isNewer(version: old.version, build: app.build)
    }
    try rejects("wrong signing key") { _ = try UpdateOffer.verified(good, for: p) }
    try rejects("modified signed notes") {
      let text = String(decoding: good, as: UTF8.self).replacingOccurrences(
        of: "fictional", with: "altered")
      _ = try UpdateOffer.verified(Data(text.utf8), for: test)
    }
    try rejects("missing signature") { _ = try UpdateOffer.verified(Data("{}".utf8), for: test) }
    try rejects("oversized feed") {
      _ = try UpdateOffer.verified(Data(repeating: 0, count: 65537), for: test)
    }
    let invalid: [[String: Any]] = [
      ["identifier": "org.example.other"], ["architecture": "x86_64"], ["filename": "other.zip"],
      ["bytes": -1], ["bytes": UpdateOffer.archiveLimit + 1], ["notes": ""], ["notes": "bad\u{7}"],
      ["sha256": "not-a-hash"], ["build": "01"], ["version": "1.1.1-beta"], ["schema": 2],
      ["minimumSystem": "latest"],
    ]
    for changed in invalid {
      try rejects("invalid signed \(changed.keys.first!)") {
        _ = try UpdateOffer.verified(signed(changed), for: test)
      }
    }
    let future = try UpdateOffer.verified(signed(["minimumSystem": "999.0"]), for: test)
    try rejects("unsupported OS") { _ = try future.isNewer(version: old.version, build: old.build) }
    try rejects("wrong installed location") { try UpdateStorage.validateTarget(url, product: test) }
    try require(UpdateDownload.permits(test.feed, product: test), "feed origin")
    try require(UpdateDownload.permits(test.archive(offer), product: test), "archive origin")
    for bad in [
      "http://github.com/", "https://github.com/another/app/releases/download/",
      "https://example.invalid/", "https://objects.githubusercontent.com:8443/file",
    ] {
      try require(!UpdateDownload.permits(URL(string: bad)!, product: test), "unexpected origin")
    }
    let now = Date()
    try require(AppUpdates.due(last: nil, now: now), "initial check")
    try require(!AppUpdates.due(last: now.addingTimeInterval(-86399), now: now), "daily limit")
    try require(AppUpdates.due(last: now.addingTimeInterval(-86400), now: now), "daily interval")
    print("Verified feed, key, version, build, platform, location, network and daily checks")

    let plan = InstallPlan(product: test, current: old, session: folder)
    let manifest = folder.appendingPathComponent("manifest.json")
    let download = folder.appendingPathComponent("download.zip")
    try good.write(to: manifest)
    try raw.dropLast().write(to: download)
    try rejects("short download") { _ = try plan.prepare() }
    var changed = raw
    changed[0] ^= 1
    try changed.write(to: download)
    try rejects("damaged archive") { _ = try plan.prepare() }
    try require(
      !FileManager.default.fileExists(atPath: folder.appendingPathComponent("Previous").path),
      "unverified data must never be extracted")
    try raw.write(to: download)
    let prepared = try plan.prepare()
    try require(prepared.replacement.codeHash == app.codeHash, "prepared identity")
    try rejects("mismatched bundle version") {
      try prepared.replacement.requireMatch(
        UpdateOffer.verified(
          signed([
            "version": "9.0.0",
            "filename": p.filename("9.0.0"),
          ]), for: test))
    }
    var attempted = false
    try rejects("failed reopen") {
      try plan.install(prepared) { path in
        attempted = true
        try require(
          try UpdateBundle(path, product: test).codeHash == app.codeHash, "installed candidate")
        throw UpdateFailure.launch
      }
    }
    try require(attempted && plan.originalIsPresent(), "atomic rollback")
    try plan.install(prepared) { path in
      try require(
        try UpdateBundle(path, product: test).codeHash == app.codeHash, "installed package")
    }
    try require(
      try UpdateBundle(prepared.replacement.path, product: test).codeHash == old.codeHash,
      "previous copy")
    print(
      "Verified corrupt download rejection, real signed bundle, failed launch rollback and successful swap"
    )
    try checkProduct(in: temp)
  }
}
