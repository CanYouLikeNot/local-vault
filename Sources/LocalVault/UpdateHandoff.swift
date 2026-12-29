import Darwin
import Foundation

// Hold the agreement pipe open until the main application actually quits.
// An abandoned, cancelled or interrupted request gives the helper no authority.
final class UpdateHandoff: @unchecked Sendable {
  private let folder: URL
  private let session: UUID
  private let command: FileHandle
  private let child: Process
  private var committed = false

  private init(folder: URL, id: UUID, command: FileHandle, child: Process) {
    self.folder = folder
    self.session = id
    self.command = command
    self.child = child
  }

  static func prepare(envelope: Data, archive: Data, app: URL, product: UpdateProduct) throws
    -> UpdateHandoff
  {
    try UpdateStorage.validateTarget(app, product: product)
    let original = try UpdateBundle(app, product: product)
    let offer = try UpdateOffer.verified(envelope, for: product)
    guard try offer.isNewer(version: original.version, build: original.build) else {
      throw UpdateFailure.metadata
    }
    try offer.verifyArchive(archive)
    try Task.checkCancellation()
    let id = UUID()
    let directory = try UpdateStorage.workspace(id, product: product, create: true)
    let child = Process()
    let commands = Pipe()
    let ready = Pipe()
    let request = UpdateHandoff(
      folder: directory, id: id, command: commands.fileHandleForWriting, child: child)
    try envelope.write(
      to: directory.appendingPathComponent("manifest.json"), options: .withoutOverwriting)
    try archive.write(
      to: directory.appendingPathComponent("download.zip"), options: .withoutOverwriting)
    try Task.checkCancellation()
    child.executableURL = app.appendingPathComponent("Contents/Helpers/ApplyUpdate")
    child.arguments = []
    child.environment = [
      "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_GB.UTF-8",
      "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
      "TMPDIR": FileManager.default.temporaryDirectory.path,
    ]
    child.currentDirectoryURL = directory
    child.standardInput = commands
    child.standardOutput = ready
    child.standardError = FileHandle.nullDevice
    try child.run()
    var response = pollfd(
      fd: ready.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
    guard poll(&response, 1, 15000) == 1,
      try ready.fileHandleForReading.read(upToCount: 1) == Data([1]), child.isRunning
    else { throw UpdateFailure.stage }
    return request
  }

  // Only the AppKit termination notification may commit the update.
  @MainActor func commit() {
    guard child.isRunning, !committed else { return }
    do {
      try command.write(contentsOf: Data(session.uuidString.utf8))
      committed = true
    } catch { return }
    try? command.close()
  }

  deinit {
    try? command.close()
    if !committed { try? FileManager.default.removeItem(at: folder) }
  }
}
