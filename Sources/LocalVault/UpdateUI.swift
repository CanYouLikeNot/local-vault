import AppKit
import Foundation

@MainActor final class AppUpdates: NSObject, ObservableObject {
  static let preference = "CheckForPublicAppUpdates"
  static let lastCheck = "LastPublicAppUpdateCheck"
  @Published private(set) var automatic = UserDefaults.standard.bool(forKey: preference)
  @Published private(set) var running = false
  private var canInstall: () -> Bool = { false }
  private var timer: Timer?
  private var task: Task<Void, Never>?
  private var commitOnQuit: UpdateHandoff?
  private var panel: NSPanel?
  private var progress: NSProgressIndicator?
  private var label: NSTextField?
  private weak var automaticItem: NSMenuItem?
  private var activeSession: UUID?

  func start(whenIdle: @escaping () -> Bool) {
    canInstall = whenIdle
    guard timer == nil, Bundle.main.bundleIdentifier == publicRelease.identifier else { return }
    NotificationCenter.default.addObserver(
      self, selector: #selector(quitting),
      name: NSApplication.willTerminateNotification, object: nil)
    NotificationCenter.default.addObserver(
      self, selector: #selector(activated),
      name: NSApplication.didBecomeActiveNotification, object: nil)
    timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.checkIfDue() }
    }
    timer?.tolerance = 60
    activated()
  }

  func addMenu(to menu: NSMenu) {
    let check = menu.addItem(
      withTitle: "Check for Updates…", action: #selector(checkNow), keyEquivalent: "")
    check.target = self
    let item = menu.addItem(
      withTitle: "Check for Updates Automatically", action: #selector(toggle), keyEquivalent: "")
    item.target = self
    item.state = automatic ? .on : .off
    automaticItem = item
  }

  @objc private func activated() {
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.checkIfDue() }
  }

  static func due(last: Date?, now: Date) -> Bool {
    guard let last else { return true }
    return now.timeIntervalSince(last) >= 86400 || last > now
  }

  private func checkIfDue() {
    guard automatic, !running, NSApp.isActive, canInstall(), NSApp.modalWindow == nil,
      Self.due(last: UserDefaults.standard.object(forKey: Self.lastCheck) as? Date, now: Date())
    else { return }
    begin(manual: false)
  }

  @objc func toggle() {
    if !automatic {
      guard
        ask(
          "Check GitHub for updates each day?",
          "While \(publicRelease.name) is open and idle, GitHub receives a request for the public release file, including your IP address. No app data is sent. You choose whether to download and restart.",
          primary: "Enable Daily Checks", secondary: "Cancel")
      else { return }
    }
    automatic.toggle()
    automaticItem?.state = automatic ? .on : .off
    UserDefaults.standard.set(automatic, forKey: Self.preference)
    if automatic { checkIfDue() }
  }

  @objc func checkNow() {
    if running {
      panel?.makeKeyAndOrderFront(nil)
      return
    }
    guard canInstall() else {
      showBusy()
      return
    }
    begin(manual: true)
  }

  private func begin(manual: Bool) {
    guard Bundle.main.bundleIdentifier == publicRelease.identifier, !running else { return }
    let session = UUID()
    activeSession = session
    running = true
    UserDefaults.standard.set(Date(), forKey: Self.lastCheck)
    task = Task { @MainActor [self] in
      defer {
        closeProgress()
        self.task = nil
        activeSession = nil
        running = false
      }
      var interactive = manual
      do {
        guard let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
          let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        else { throw UpdateFailure.target }
        if manual { showProgress("Checking GitHub for updates…") }
        let data = try await UpdateDownload.fetch(publicRelease)
        try Task.checkCancellation()
        closeProgress()
        let offer = try UpdateOffer.verified(data, for: publicRelease)
        guard try offer.isNewer(version: version, build: build) else {
          if manual {
            inform(
              "You’re up to date",
              "\(publicRelease.name) \(version) is the latest version on this update channel.")
          }
          return
        }
        if !manual && (!automatic || !NSApp.isActive || NSApp.modalWindow != nil || !canInstall()) {
          return
        }
        interactive = true
        guard canInstall() else {
          showBusy()
          return
        }
        let app = Bundle.main.bundleURL
        try UpdateStorage.validateTarget(app, product: publicRelease)
        let size = ByteCountFormatter.string(fromByteCount: Int64(offer.bytes), countStyle: .file)
        guard
          ask(
            "\(publicRelease.name) \(offer.version) is available",
            "You have \(version).\n\n\(offer.notes)\n\nThe download will be verified before you choose to restart.",
            primary: "Download (\(size))")
        else { return }
        guard canInstall() else {
          showBusy()
          return
        }
        showProgress("Downloading \(publicRelease.name) \(offer.version)…", maximum: offer.bytes)
        let archive = try await UpdateDownload.fetch(publicRelease, offer: offer) {
          [weak self] count in
          Task { @MainActor in
            guard self?.activeSession == session else { return }
            self?.progress?.doubleValue = Double(count)
          }
        }
        try Task.checkCancellation()
        label?.stringValue = "Verifying the signed download…"
        let staged = Task.detached(priority: .userInitiated) {
          try UpdateHandoff.prepare(
            envelope: data, archive: archive, app: app, product: publicRelease)
        }
        let verified = try await withTaskCancellationHandler {
          try await staged.value
        } onCancel: {
          staged.cancel()
        }
        try Task.checkCancellation()
        closeProgress()
        guard canInstall() else {
          showBusy()
          return
        }
        guard
          ask(
            "Install \(publicRelease.name) \(offer.version) and restart?",
            "\(publicRelease.installAdvice)\n\nThe previous app will be kept in Library → Application Support → CanYouLikeNot Updates → \(publicRelease.repository).",
            primary: "Install and Restart", secondary: "Cancel")
        else { return }
        guard canInstall() else {
          showBusy()
          return
        }
        commitOnQuit = verified
        NSApp.terminate(nil)
        // A cancelled termination must not silently authorise a later quit.
        commitOnQuit = nil
      } catch {
        closeProgress()
        guard interactive, !Task.isCancelled else { return }
        inform(
          "Update could not continue",
          (error as? UpdateFailure ?? .stage).localizedDescription
            + " Your installed app is unchanged.")
      }
    }
  }

  @objc private func quitting() {
    if let request = commitOnQuit { request.commit() } else { task?.cancel() }
  }

  private func showBusy() {
    inform("Finish the current task first", publicRelease.busyMessage)
  }

  private func inform(_ title: String, _ body: String) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = body
    alert.addButton(withTitle: "OK")
    alert.runModal()
  }

  private func ask(_ title: String, _ body: String, primary: String, secondary: String = "Later")
    -> Bool
  {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = body
    alert.addButton(withTitle: primary)
    alert.addButton(withTitle: secondary).keyEquivalent = "\u{1b}"
    return alert.runModal() == .alertFirstButtonReturn
  }

  private func showProgress(_ text: String, maximum: Int? = nil) {
    let window = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 410, height: 122),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.isRestorable = false
    window.title = "\(publicRelease.name) Update"
    window.level = .floating
    window.hidesOnDeactivate = true
    let status = NSTextField(labelWithString: text)
    status.frame = NSRect(x: 22, y: 79, width: 366, height: 22)
    status.font = .systemFont(ofSize: 13, weight: .medium)
    let indicator = NSProgressIndicator(frame: NSRect(x: 22, y: 57, width: 366, height: 12))
    indicator.style = .bar
    indicator.isIndeterminate = maximum == nil
    indicator.maxValue = Double(maximum ?? 1)
    indicator.startAnimation(nil)
    let button = NSButton(title: "Cancel", target: self, action: #selector(cancel))
    button.keyEquivalent = "\u{1b}"
    button.frame = NSRect(x: 298, y: 12, width: 96, height: 32)
    for control in [status, indicator, button] { window.contentView?.addSubview(control) }
    window.center()
    window.makeKeyAndOrderFront(nil)
    panel = window
    progress = indicator
    label = status
  }

  @objc private func cancel() {
    task?.cancel()
    closeProgress()
  }
  private func closeProgress() {
    progress?.stopAnimation(nil)
    panel?.close()
    panel = nil
    progress = nil
    label = nil
  }
}
