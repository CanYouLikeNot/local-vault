import SwiftUI
import AppKit

// The current main window can be a transient AirDrop panel. Lock on closure of
// the actual editor, including when another window has become main.
struct EditorCloseGuard: NSViewRepresentable {
    var onClose: () -> Void

    func makeNSView(context: Context) -> Observer {
        let v=Observer()
        v.handler=onClose
        return v
    }
    func updateNSView(_ v: Observer, context: Context) { v.handler=onClose }
    static func dismantleNSView(_ v: Observer, coordinator: ()) { v.detach() }
    final class Observer: NSView {
        var handler: (() -> Void)?
        private var subscription: NSObjectProtocol?
        func detach() {
            if let subscription { NotificationCenter.default.removeObserver(subscription) }
            subscription=nil
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard let window else { return }
            subscription=NotificationCenter.default.addObserver(
                forName:NSWindow.willCloseNotification,object:window,queue:.main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.handler?() }
            }
        }
        deinit { if let subscription { NotificationCenter.default.removeObserver(subscription) } }
    }
}
