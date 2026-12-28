import SwiftUI
import AppKit
import VaultCore

struct WelcomeView:View{
    @ObservedObject var m:Model
    @State private var copied=false
    private let prompt="Use Local Vault to find the latest practice invoice total. Ask for my approval, then end the session."
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:22){
                VaultHero("Your vault is ready","Private on this Mac"){
                    Button("Import passwords"){m.tab = .transfer}.buttonStyle(PrimaryStyle(deep:true))
                    Button("Add a login"){m.sheet=Modal(.edit,entry:Entry())}.buttonStyle(SecondaryStyle())
                }
                HStack{
                    Text("Before your first sign-in").font(.system(size:18,weight:.semibold)).tracking(-0.35)
                    Spacer()
                    CapsuleLabel(text:m.ready ? "Codex service ready" : "Service offline",good:m.ready)
                }
                step("smartphone",m.online ? "Your iPhone is connected":"Pair your iPhone",
                     m.online ? "Approve one task and one account at a time. Keep Local Vault running." : "Connect Tailscale on both devices. In Settings, scan the code and finish pairing in Safari."){
                    Button(m.online ? "Settings":"Set up iPhone"){m.tab = .settings}.buttonStyle(SecondaryStyle())
                }
                Rule()
                step("shield-check","Test an approval with Codex","Use the fictional practice account. Decline once, then try again and approve from your phone."){
                    Button(copied ? "Copied":"Copy prompt"){
                        let p=NSPasteboard.general;p.clearContents()
                        copied=p.setString(prompt,forType:.string)
                        DispatchQueue.main.asyncAfter(deadline:.now()+3){copied=false}
                    }.buttonStyle(SecondaryStyle()).help(prompt)
                }
                Text(prompt).font(.system(size:13)).foregroundStyle(Ink.secondary).lineSpacing(2)
                    .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                    .padding(13).background(Ink.pane,in:RoundedRectangle(cornerRadius:8)).padding(.leading,32).padding(.top,-8)
                Rule()
                step("folder-key","Bring your logins across","Select several CSV exports together and check for conflicts before saving. Keep your originals."){
                    Button("Open Import"){m.tab = .transfer}.buttonStyle(SecondaryStyle())
                }
            }.frame(maxWidth:830).padding(.horizontal,44).padding(.vertical,25).frame(maxWidth:.infinity)
        }
    }
    private func step<C:View>(_ icon:String,_ title:String,_ text:String,@ViewBuilder actions:()->C)->some View{
        HStack(alignment:.top,spacing:14){
            Glyph(icon,18).foregroundStyle(Ink.muted).padding(.top,2)
            SettingLine(title,text,content:actions)
        }
    }
}

struct TransferView:View{
    @ObservedObject var m:Model
    @State private var confirm=false
    private var mounted:Bool {m.transferState == .mounted}
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:17){
                Heading("Import passwords","Review your exports together. Your original password managers stay unchanged.")
                if let report=m.lastImport{receipt(report)}
                space
                Panel{
                    Overline("2   ·   Export each source")
                    SettingLine("Apple Passwords","Choose File → Export All Passwords to File. Save in the temporary folder as Apple.csv."){
                        Button("Open Passwords"){open("/System/Applications/Passwords.app")}.buttonStyle(SecondaryStyle())
                    }
                    Rule()
                    SettingLine("Google Password Manager","In each Chrome profile, choose Passwords and autofill → Google Password Manager → Settings → Export passwords → Download file. Use a different name for each profile."){
                        Button("Open Chrome"){open("/Applications/Google Chrome.app")}.buttonStyle(SecondaryStyle())
                    }
                    Text("Check where Chrome saves downloads first. For another manager, choose a UTF-8 CSV with column headings.").font(.system(size:12.5)).foregroundStyle(Ink.muted).fixedSize(horizontal:false,vertical:true)
                }
                Panel{
                    SettingLine("3   ·   Review and save","Select up to 16 files together. Duplicates are skipped. Conflicting logins wait for your choice."){
                        Button("Choose files…"){m.selectExports()}.buttonStyle(PrimaryStyle()).disabled(m.transferBusy).help("Select multiple exports together  ⌘I")
                    }
                }
                Text("Exports contain readable passwords. Never share them in chat or Folio. After checking the import, eject the folder and remove any other temporary copies privately.")
                    .font(.system(size:13)).lineSpacing(2).foregroundStyle(Ink.secondary).fixedSize(horizontal:false,vertical:true)
            }.padding(.horizontal,30).padding(.top,22).padding(.bottom,35)
        }
        .onAppear{m.checkTransfer()}
        .confirmationDialog(mounted ? "Eject and discard temporary exports?" : "Remove the old temporary image?",isPresented:$confirm){
            Button(mounted ? "Eject and discard copies" : "Remove temporary image",role:.destructive){m.ejectConfirmed()}
            Button("Cancel",role:.cancel){}
        }message:{
            Text("Only the contents of this temporary folder are discarded. They cannot be recovered. First check that your original password managers still hold your logins.")
        }
    }
    private var space:some View{
        Panel{
            HStack{
                Overline("1   ·   Choose a private location")
                Spacer()
                if m.transferBusy {ProgressView().controlSize(.small)}
                if mounted {CapsuleLabel(text:"Exports accessible",good:false)}
            }
            Group{
                switch m.transferState{
                case .empty:
                    SettingLine("Temporary encrypted folder","Optional. Use only for export copies. Files are readable while mounted and unrecoverable after ejection."){
                        Button("Create folder"){m.prepareTransfer()}.buttonStyle(SecondaryStyle())
                    }
                case .mounted:
                    SettingLine("Vault Transfer","In a save window, press ⇧⌘G, paste the copied path and press Return."){
                        HStack(spacing:8){
                            Button("Copy path"){m.copyFolder()}.buttonStyle(SecondaryStyle())
                            Button("Show folder"){m.showTransfer()}.buttonStyle(SecondaryStyle())
                        }
                    }
                    Rule()
                    SettingLine("Eject after review","Locking or quitting Local Vault leaves the folder accessible."){
                        Button("Eject…"){confirm=true}.buttonStyle(SecondaryStyle())
                    }
                case .detached:
                    SettingLine("Folder ejected","This temporary image can no longer be opened. Remove it before creating another."){
                        Button("Clear image…"){confirm=true}.buttonStyle(SecondaryStyle())
                    }
                case .uncertain:
                    SettingLine("Check the temporary folder","Its identity or encryption couldn’t be verified. Do not save files there. Check Finder and try again."){
                        Button("Check again"){m.checkTransfer()}.buttonStyle(SecondaryStyle())
                    }
                }
            }.disabled(m.transferBusy)
        }
    }
    private func receipt(_ report:ImportReport)->some View{
        Panel{
            HStack{
                Overline("Last review  ·  \(report.files) \(report.files==1 ? "file":"files")")
                Spacer()
                if m.canUndo {Button("Undo import"){m.sheet=Modal(.undo)}.buttonStyle(SecondaryStyle())}
            }
            Text(report.summary).fontWeight(.medium)
            Text("\(report.enabled) new logins enabled for requests. \(report.excludedKeys) authenticator keys left behind. Confirm websites and add MFA instructions in Edit.")
                .font(.callout).foregroundStyle(Ink.secondary)
        }
    }
    private func open(_ path:String){
        guard m.isOpen else{return}
        NSWorkspace.shared.openApplication(at:URL(fileURLWithPath:path),configuration:.init()){app,error in
            if app==nil || error != nil {Task{@MainActor in m.warning="Open your password manager directly on the Mac."}}
        }
    }
}
