import SwiftUI
import AppKit
import VaultCore

@main enum Startup {
    @MainActor static func main(){
        if CommandLine.arguments.dropFirst().first=="--mcp" {Runtime.stdio()}
        LocalVaultApp.main()
    }
}
final class AppDelegate:NSObject,NSApplicationDelegate{
    func applicationDidFinishLaunching(_ n:Notification){
        NSApp.setActivationPolicy(.regular)
        for w in NSApp.windows { w.isRestorable=false;w.sharingType = .none;w.center() }
        NSApp.activate(ignoringOtherApps:true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool{false}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows visible:Bool)->Bool{
        if !visible {sender.windows.first(where:{$0.canBecomeMain})?.makeKeyAndOrderFront(nil)}
        return true
    }
}
struct LocalVaultApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model=Model()
    @StateObject private var updates=AppUpdates()
    var body:some Scene{
        Window("Local Vault",id:"main"){
            RootView(m:model)
                .frame(minWidth:990,minHeight:676)
                .onAppear{[model] in
                    model.begin()
                    guard model.installed,!model.unsafeBuild else {return}
                    updates.start{[weak model] in model?.idleForUpdate == true}
                }
                .background(EditorCloseGuard(onClose:{model.lock()}).frame(width:0,height:0))
                .onDisappear { if model.isOpen || model.checking != nil { model.lock() } }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width:1110,height:740)
        .commands{
            CommandGroup(after:.appInfo){
                Button("Check for Updates…"){updates.checkNow()}.disabled(updates.running)
                Toggle("Check for Updates Automatically", isOn:Binding(
                    get:{updates.automatic}, set:{value in if value != updates.automatic {updates.toggle()}}))
            }
            CommandGroup(replacing:.newItem){
                Button("New login"){model.sheet=Modal(.edit,entry:Entry())}.keyboardShortcut("n").disabled(!model.isOpen || model.checking != nil || model.sheet != nil)
                Button("Import passwords…"){model.tab = .transfer;model.selectExports()}.keyboardShortcut("i").disabled(!model.isOpen || model.checking != nil || model.sheet != nil || model.reviewID != nil || model.transferBusy)
                Divider()
                Button("Lock editor"){model.lock()}.keyboardShortcut("l").disabled(!model.isOpen && model.checking == nil)
                Button("Stop agent access"){model.cancelCheck();model.end();model.stopAway()}.keyboardShortcut("k",modifiers:[.command,.shift])
            }
        }
        MenuBarExtra("Local Vault", systemImage:model.active != nil ? "lock.badge.clock" : "lock.shield"){
            Tray(m:model)
        }
    }
}
struct Tray:View{
    @Environment(\.openWindow) var openWindow
    @ObservedObject var m:Model
    var body:some View{
        Text(m.online ? "Away mode is on" : "Away mode is off")
        if m.transferState == .mounted {Text("Temporary exports are accessible")}
        Button(m.active == nil ? "Open Local Vault":"Review sign-in"){
            openWindow(id:"main");NSApp.activate(ignoringOtherApps:true)
            if m.active != nil {m.tab = .requests}
        }
        if m.isOpen {Button("Lock editor"){m.lock()}}
        if m.active != nil {Button("End active task"){m.end()}}
        if m.online||m.arming{Button("Stop away access"){m.cancelCheck();m.stopAway()}}
        Divider()
        Button("Quit Local Vault"){NSApp.terminate(nil)}
    }
}

