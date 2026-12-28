// Off-screen guard test. No user windows, records or authentication contexts.
import AppKit

@main enum EditorWindowQA {
    @MainActor static func main() {
        _ = NSApplication.shared
        let make = { NSWindow(contentRect: .init(x:0,y:0,width:200,height:80),
                              styleMask:[.titled,.closable],backing:.buffered,defer:true) }
        let editor = make(), panel = make()
        let watcher=EditorCloseGuard.Observer()
        var n=0
        watcher.handler={n += 1}
        editor.contentView!.addSubview(watcher)
        let signal = { (w:NSWindow) in
            NotificationCenter.default.post(name:NSWindow.willCloseNotification,object:w)
        }
        signal(panel)
        precondition(n==0)
        signal(editor)
        precondition(n==1)
        watcher.removeFromSuperview()
        signal(editor)
        precondition(n==1)
        panel.contentView!.addSubview(watcher)
        signal(editor)
        precondition(n==1)
        signal(panel)
        precondition(n==2)
        watcher.detach()
        signal(panel)
        precondition(n==2)
        print("Editor close observed. Unrelated window ignored. Detach and reattachment verified.")
    }
}
