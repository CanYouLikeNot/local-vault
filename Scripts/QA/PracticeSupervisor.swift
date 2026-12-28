// Only built in a disposable QA bundle. No owner store, device prompt or production IPC.
import Foundation
import AppKit
import VaultCore

@main
struct PracticeSupervisor {
    @MainActor static func main() async {
        guard Bundle.main.bundleIdentifier == "local.mac.LocalVault.Fixture",
              Bundle.main.bundleURL.deletingLastPathComponent().lastPathComponent.hasPrefix("lv-fixture-"),
              (try? Runtime.validate()) != nil else { exit(2) }
        if CommandLine.arguments.dropFirst().first == "--mcp" { Runtime.stdio() }
        guard let message = readLine(), let raw = message.data(using: .utf8),
              let candidate = try? JSONSerialization.jsonObject(with: raw) as? [String:String],
              let site = candidate["site"], site == "https://phone.vault.example",
              let credential = candidate["credential"], let key = candidate["publicKey"],
              let browserKey = candidate["deviceKey"] else { exit(3) }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        signal(SIGPIPE, SIG_IGN)
        let model = Model()
        // The only initial data is an ephemeral public test identity. Do not call begin() or unlock().
        var empty = Records()
        empty.enableAway = true
        empty.phone = Pairing(credential: credential, publicKey: key, deviceKey: browserKey, site: site)
        model.records = empty
        model.installed = true
        model.connect()
        for _ in 0..<200 {
            if model.online { break }
            if model.warning != nil { model.terminate(); exit(4) }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        guard model.online, model.count == 0, model.all.isEmpty else { model.terminate(); exit(5) }
        model.lock()
        guard !model.isOpen, model.online, model.ready else { model.terminate(); exit(6) }
        print("LOCKED_READY")
        fflush(stdout)
        let finished = Task.detached { _ = readLine() }
        let timeout = Task {
            try? await Task.sleep(nanoseconds: 135_000_000_000)
            if !Task.isCancelled { model.terminate(); exit(7) }
        }
        await finished.value
        timeout.cancel()
        let clean = !model.isOpen && model.active == nil && model.online && model.count == 0
        model.terminate()
        guard clean, !model.online else { exit(8) }
        print("LOCKED_CLOSED")
        fflush(stdout)
    }
}
