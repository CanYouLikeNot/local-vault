import AppKit
import Darwin
import Foundation

// This helper accepts no paths, URLs or command line options. The GUI passes only
// a fresh workspace UUID over a pipe when macOS confirms normal termination.
@main enum Installer {
  private static func executable(_ pid: pid_t) throws -> URL {
    var buffer = [CChar](repeating: 0, count: 4096)
    guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { throw UpdateFailure.target }
    return URL(fileURLWithPath: String(cString: buffer))
  }

  private static func receive() throws -> InstallPlan {
    let pid = getppid()
    guard pid > 1, CommandLine.arguments.count == 1 else { throw UpdateFailure.target }
    let host = try executable(pid)
    let app = host.deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent()
    let helper = app.appendingPathComponent("Contents/Helpers/ApplyUpdate")
    guard try executable(getpid()).path == helper.path,
      host.path == app.appendingPathComponent("Contents/MacOS/\(publicRelease.executable)").path
    else { throw UpdateFailure.target }
    try UpdateStorage.validateTarget(app, product: publicRelease)
    let original = try UpdateBundle(app, product: publicRelease)
    try FileHandle.standardOutput.write(contentsOf: Data([1]))
    guard let data = try FileHandle.standardInput.read(upToCount: 37), data.count == 36,
      let text = String(data: data, encoding: .ascii), let id = UUID(uuidString: text)
    else { throw UpdateFailure.stage }
    for _ in 0..<600 {
      if getppid() != pid { break }
      usleep(50_000)
    }
    guard getppid() != pid else { throw UpdateFailure.target }
    let directory = try UpdateStorage.workspace(id, product: publicRelease, create: false)
    return InstallPlan(product: publicRelease, current: original, session: directory)
  }

  private static func openApp(_ url: URL) throws {
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = [url.path]
    open.standardInput = FileHandle.nullDevice
    open.standardOutput = FileHandle.nullDevice
    open.standardError = FileHandle.nullDevice
    try open.run()
    open.waitUntilExit()
    guard open.terminationStatus == 0 else { throw UpdateFailure.launch }
  }

  @MainActor static func main() {
    umask(0o077)
    guard let plan = try? receive() else { exit(1) }
    let manager = FileManager.default
    do {
      let prepared = try plan.prepare()
      try UpdateStorage.validateTarget(plan.current.path, product: publicRelease)
      guard
        NSRunningApplication.runningApplications(withBundleIdentifier: publicRelease.identifier)
          .isEmpty
      else { throw UpdateFailure.target }
      try plan.install(prepared, launch: openApp)
      for file in ["manifest.json", "download.zip", "Previous/LICENSE", "Previous/NOTICE.txt"] {
        try? manager.removeItem(at: plan.session.appendingPathComponent(file))
      }
    } catch {
      let original = plan.originalIsPresent()
      let reason = (error as? UpdateFailure ?? .stage).localizedDescription
      if original { try? manager.removeItem(at: plan.session) }
      let app = NSApplication.shared
      app.setActivationPolicy(.accessory)
      let alert = NSAlert()
      alert.messageText = "\(publicRelease.name) could not finish updating"
      alert.informativeText =
        reason
        + (original
          ? " The previous app is still in place."
          : " Check the original app and the Previous folder before opening either copy.")
      alert.addButton(withTitle: original ? "Reopen Previous Version" : "Show Update Folder")
      alert.addButton(withTitle: "Close")
      app.activate(ignoringOtherApps: true)
      if alert.runModal() == .alertFirstButtonReturn {
        if original {
          try? openApp(plan.current.path)
        } else {
          NSWorkspace.shared.open(plan.session)
        }
      }
      exit(1)
    }
  }
}
