import SwiftUI
import VaultCore
import CoreImage
import CoreImage.CIFilterBuiltins

struct PairCode:View {
    let uri:String
    var image:CGImage?{
        let f=CIFilter.qrCodeGenerator()
        f.message=Data(uri.utf8);f.correctionLevel="M"
        guard let result=f.outputImage?.transformed(by:CGAffineTransform(scaleX:6,y:6)) else{return nil}
        return CIContext().createCGImage(result,from:result.extent)
    }
    var body:some View{
        if let image {
            Image(decorative:image,scale:1).interpolation(.none).resizable().frame(width:196,height:196)
                .padding(18).background(.white,in:RoundedRectangle(cornerRadius:10)).privacySensitive()
                .accessibilityLabel("Temporary pairing QR code")
        }
    }
}

private struct PhoneReviewSettings:View {
    @ObservedObject var m:Model
    let plan:PhoneReviewPlan
    @State private var pending:PhoneReviewPlan?
    @State private var confirmRemove=false
    var body:some View {
        Panel {
            HStack {
                Overline("Ask on my iPhone")
                Spacer()
                CapsuleLabel(text:"\(plan.included) included",good:plan.included>0)
            }
            SettingLine("Approve from a Codex link","Open the private link on your paired iPhone. Check the website, account and task. The Mac editor can stay locked.") {
                if plan.count>0 {
                    Button(plan.count==1 ? "Include 1 login…" : "Include \(plan.count) logins…"){pending=plan}
                        .buttonStyle(PrimaryStyle())
                        .disabled(!m.online || m.active != nil || m.checking != nil)
                }else if plan.included>0 {
                    Button("Remove selection…"){confirmRemove=true}.buttonStyle(SecondaryStyle())
                }
            }
            if plan.needsWebsite>0 {
                Divider()
                SettingLine(plan.needsWebsite==1 ? "1 login needs a website":"\(plan.needsWebsite) logins need a website","Access stays private until you supply an official HTTPS sign-in page in Edit.") {
                    Button("Review websites"){m.query="";m.selection=nil;m.reveals=nil;m.tab = .websites}.buttonStyle(SecondaryStyle())
                }
            }
            if plan.heldBack>0 {
                Text("\(plan.heldBack) more logins exceed the 100-account limit for one site.").font(.callout).foregroundStyle(.secondary)
            }
            if !m.online {
                Text("Enable Away mode to include logins.").font(.callout).foregroundStyle(.secondary)
            }
            if plan.included>0 && plan.count>0 {
                Button("Remove selection…"){confirmRemove=true}.buttonStyle(.link)
            }
        }
        .confirmationDialog(pending?.count==1 ? "Include this login for iPhone approval?":"Include \(pending?.count ?? 0) logins for iPhone approval?",
                            isPresented:Binding(get:{pending != nil},set:{if !$0 {pending=nil}}),presenting:pending) { displayed in
            Button("Include for iPhone approval"){m.includePhoneLogins(displayed)}
            Button("Cancel",role:.cancel){}
        } message:{_ in
            Text("Include all eligible saved versions, including any you removed from this selection. Check the exact site on your iPhone every time. Each approval covers one account and one task for up to 15 minutes. Future imports stay private.")
        }
        .confirmationDialog("Remove the iPhone-only selection?",isPresented:$confirmRemove) {
            Button("Remove selection",role:.destructive){m.removePhoneLogins()}
            Button("Cancel",role:.cancel){}
        } message:{
            Text("This ends active access. Your logins, paired phone and individually confirmed websites are preserved.")
        }
    }
}

struct Preferences:View{
    @ObservedObject var m:Model
    @State var confirmRemove=false
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:18){
                Heading("Settings","Keep the editor private and decide how Codex can request access.")
                Panel{
                    HStack{Overline("Your iPhone");Spacer();CapsuleLabel(text:m.online ? "Away mode on":"Away mode off",good:m.online)}
                    if let qr=m.pairingURL{
                        HStack(spacing:22){
                            PairCode(uri:qr)
                            VStack(alignment:.leading,spacing:12){
                                Text("Pair your iPhone").font(.title3.bold())
                                Text("With Tailscale connected, use AirDrop or scan the code with Camera. Open in Safari, save the passkey and compare the six digits.")
                                Text("Choose only your own iPhone under My Devices. The link and QR code expire together after three minutes.").font(.callout).foregroundStyle(.secondary)
                                HStack(spacing:10){
                                    Button("AirDrop to iPhone…"){m.offerPairingByAirDrop()}.buttonStyle(PrimaryStyle())
                                    Button("Cancel pairing"){m.cancelPairing()}.buttonStyle(SecondaryStyle())
                                }
                            }
                        }
                    }else if let p=m.candidate{
                        Text("Do the numbers match your iPhone?").font(.headline)
                        Text(p.code).font(.system(size:34,weight:.medium,design:.monospaced)).tracking(6).privacySensitive()
                        Text("Approving pairs this browser and allows one phone-approved task at a time while the editor is locked. The temporary working set is cleared when you quit.")
                        HStack{Button("Match and enable Away mode"){m.confirmPair()}.buttonStyle(PrimaryStyle())
                            Button("Cancel"){m.cancelPairing()}.buttonStyle(SecondaryStyle())}
                    }else if m.arming{
                        HStack{ProgressView().controlSize(.small);Text("Starting your private Tailscale connection…");Spacer();Button("Cancel"){m.cancelPairing()}}
                    }else{
                        if m.records?.phone != nil{
                            SettingLine("Paired browser",m.online ? "\(m.count) eligible logins. Approvals expire after one task.":"Use the browser you paired. You can remove a device if it is lost."){
                                if m.online{Button("Disable Away mode"){m.disableRemote()}.buttonStyle(SecondaryStyle())}
                                else {Button("Enable Away mode"){m.enableRemote()}.buttonStyle(PrimaryStyle()).disabled(!m.ready)}
                            }
                            Button("Remove paired iPhone…"){confirmRemove=true}.buttonStyle(.link)
                                .confirmationDialog("Remove this iPhone and end remote access?",isPresented:$confirmRemove){
                                    Button("Remove pairing",role:.destructive){m.disableRemote(forget:true)}
                                    Button("Cancel",role:.cancel){}
                                }
                        }else{
                            SettingLine("Approve while you’re away","Tailscale HTTPS can list this Mac’s network name in public certificate logs. Your chosen chat receives the private approval link."){
                                Button("Pair iPhone"){m.pair()}.buttonStyle(PrimaryStyle()).disabled(!m.ready||m.active != nil)
                            }
                        }
                        Divider()
                        Text("Keep Local Vault running and your Mac awake. After sleep, a restart or quitting, unlock once on the Mac.").font(.callout).foregroundStyle(.secondary)
                    }
                }
                if let r=m.records,r.phone != nil {
                    PhoneReviewSettings(m:m,plan:PhoneReviewPlan(r))
                }
                Panel{
                    Overline("Local security")
                    SettingLine("Lock editor after","Agent activity never keeps the editor unlocked."){
                        Picker("",selection:Binding(get:{m.records?.lockMinutes ?? 5},set:{m.changeSettings(minutes:$0)})){
                            ForEach([1,2,5,10,15,30],id:\.self){v in Text("\(v) min").tag(v)}
                        }.labelsHidden().frame(width:107)
                    }
                    Divider()
                    SettingLine("Never allow agents","Optional exclusion list. Switch this on, then mark individual logins in Edit. Every other login still requires approval."){
                        Toggle("",isOn:Binding(get:{m.records?.useExclusions ?? false},set:{m.changeSettings(exclusions:$0)})).toggleStyle(.switch).labelsHidden()
                    }
                    if m.records?.useExclusions==true {Text("\(m.all.filter(\.excluded).count) excluded accounts").font(.callout).foregroundStyle(.secondary)}
                }
                Panel{
                    Overline("Recovery")
                    SettingLine("Encrypted backup","Create a portable snapshot with a new offline recovery key. Keep the file and key separately. There is no daily passphrase."){
                        Button("Create backup…"){m.makeBackup()}.buttonStyle(SecondaryStyle())
                    }
                    Divider()
                    SettingLine("Test recovery","Check that your key opens a backup and compare it with this vault. Nothing is restored."){
                        Button("Check backup…"){m.restoreFile(checkOnly:true)}.buttonStyle(SecondaryStyle())
                    }
                }
                Panel{
                    SettingLine("Codex MCP",m.ready ? "Local request service running. No passwords are returned in tool replies.":"Sign-in service is offline."){
                        if !m.ready {Button("Reconnect"){m.connect()}}
                        else{CapsuleLabel(text:"Local service")}
                    }
                }
            }.padding(.horizontal,28).padding(.bottom,36)
        }
    }
}

struct Requests:View {
    @ObservedObject var m:Model
    @State private var phonePermission=false
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:20){
                Heading("Sign-in requests","Approve one account for one task. You can stop access here or on your paired iPhone.")
                if let a=m.active{
                    Panel{
                        HStack{
                            Glyph(a.away ? "smartphone":"laptop").foregroundStyle(Ink.muted)
                            Overline(a.away ? "Paired iPhone":"On this Mac")
                            Spacer()
                            TimelineView(.periodic(from:.now,by:1)){ context in
                                let secs=max(0,Int((a.phase=="pending" ? 120.0:900.0)-context.date.timeIntervalSince(a.began)))
                                Text(String(format:"%d:%02d",secs/60,secs%60)).font(.system(size:12).monospacedDigit()).foregroundStyle(Ink.muted)
                            }
                            CapsuleLabel(text:["pending":"Awaiting approval","needs_owner":"Your turn","ready":"Signed in","signing_in":"Signing in"][a.phase] ?? "Checking",good:a.phase=="ready")
                        }
                        Text(a.request.origin).font(.system(size:22,weight:.semibold)).textSelection(.disabled)
                        Divider()
                        Overline("Task supplied by the agent")
                        Text(verbatim:a.request.task).font(.system(size:16)).fixedSize(horizontal:false,vertical:true)
                        if a.away{
                            Text("This request is bound to your paired iPhone. Only a signed phone approval can release this login.").foregroundStyle(.secondary)
                        }else if a.phase=="pending"{
                            if m.matches.isEmpty{
                                Text("No eligible login. Check the exact site, saved alias and any exclusions. No password has been used.").foregroundStyle(.secondary)
                            }else{
                                if m.matches.count>1{
                                    Picker("Choose account",selection:$m.chosen){Text("Select privately").tag(nil as UUID?)
                                        ForEach(m.matches){entry in Text(entry.displayAlias).tag(Optional(entry.id))}}
                                }
                                if let e=m.selectedLogin{
                                    HStack(spacing:10){
                                        Glyph("user-round").foregroundStyle(Ink.muted)
                                        Text(e.displayAlias).fontWeight(.semibold)
                                        Text("·").foregroundStyle(Ink.faint)
                                        Text((["Password"]+e.factors.map(\.label)).joined(separator:" · ")).foregroundStyle(Ink.secondary)
                                    }.padding(.horizontal,12).padding(.vertical,10).frame(maxWidth:.infinity,alignment:.leading).background(Ink.subtle,in:RoundedRectangle(cornerRadius:7))
                                    Text("The site may allow more than this task requires. Approve only your own request. Access lasts up to 15 minutes.").font(.system(size:13)).foregroundStyle(Ink.secondary)
                                }
                            }
                        }else if a.phase=="needs_owner"{
                            if let info=m.all.first(where:{$0.id==a.entryID}){
                                Text(info.factors.map(\.label).joined(separator:" · ")).font(.headline)
                                if !info.directions.isEmpty {Text(info.directions).privacySensitive()}
                            }
                            if a.kind=="code"{
                                HStack{
                                    SecureField("One-time code",text:$m.secretCode).textContentType(.oneTimeCode).textFieldStyle(.roundedBorder).frame(maxWidth:210)
                                    Button("Use once"){m.supply(m.secretCode)}.buttonStyle(PrimaryStyle()).disabled(m.secretCode.count<4)
                                }
                            }
                            Text("Complete the step in the dedicated Chrome window, or open your nearby iPhone with separate permission. Never send a code to chat.").foregroundStyle(.secondary)
                            HStack{
                                Button("Check sign-in"){m.checkLogin()}.buttonStyle(SecondaryStyle())
                                Button("Use nearby iPhone…"){phonePermission=true}.buttonStyle(SecondaryStyle()).disabled(a.usedPhone)
                                    .confirmationDialog("Open iPhone Mirroring once for this sign-in?",isPresented:$phonePermission){
                                        Button("Allow this time"){m.phoneHandover()}
                                        Button("I’ll do it myself",role:.cancel){}
                                    }message:{Text("This opens the paired phone for you to complete the challenge. Face ID may require the physical device.")}
                            }
                        }else if a.phase=="ready"{Text("Codex can now work in the approved session.").font(.headline)}
                        else{ProgressView().controlSize(.small)}
                        Divider()
                        HStack(spacing:10){
                            Spacer()
                            if a.phase=="pending" {
                                Button("Deny"){m.end("denied")}.buttonStyle(SecondaryStyle())
                                if !a.away && m.selectedLogin != nil {
                                    Button("Approve once"){m.allowLocal()}.buttonStyle(PrimaryStyle())
                                }
                            }else{
                                Button("Stop session"){m.end()}.buttonStyle(PrimaryStyle(danger:true))
                            }
                        }
                    }
                }else{
                    Panel{
                        HStack{Image(systemName:"shield.lefthalf.filled").foregroundStyle(Ink.leaf).font(.title);Text(m.lastAccess).font(.title3.bold())}
                        Text("Ask Codex to carry out a task using an account alias and its exact website. Your credentials stay on the Mac.").foregroundStyle(.secondary)
                        Label("Only confirmed HTTPS sites are eligible.",systemImage:"checkmark.shield")
                        Label("Agent requests do not return passwords, cookies or MFA notes.",systemImage:"eye.slash")
                        Divider()
                        SettingLine(m.online ? "Your iPhone is paired":"Approve from your iPhone",m.online ? "\(m.count) eligible logins. Keep Local Vault running.":"For remote tasks, pair your phone once and enable Away mode."){
                            Button("Settings"){m.tab = .settings}.buttonStyle(SecondaryStyle())
                        }
                    }
                    Panel{
                        HStack{Glyph("book-open").foregroundStyle(Ink.muted);Text("Try a practice sign-in").font(.headline)}
                        Text("Send this to Codex in a new chat. The practice website runs entirely on this Mac and uses a fictional account.").foregroundStyle(Ink.secondary)
                        Text("Use Local Vault to find the latest practice invoice total at https://demo.localvault.example. End the session afterwards.")
                            .textSelection(.enabled).padding(12).frame(maxWidth:.infinity,alignment:.leading).background(Ink.subtle,in:RoundedRectangle(cornerRadius:7))
                    }
                }
            }.padding(.horizontal,28).padding(.bottom,25)
        }
    }
}

