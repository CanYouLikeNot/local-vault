import SwiftUI
import VaultCore

struct ModalView:View{
    @ObservedObject var m:Model
    let item:Modal
    @State private var recoverKey=""
    @State private var savedKey=false
    @State private var showKey=false
    @State private var recovered:Records?
    @State private var checked:(count:Int,matches:Bool)?
    var body:some View{
        VStack(alignment:.leading,spacing:15){
            if let msg=m.warning{Banner(text:msg,error:true){m.warning=nil}}
            switch item.kind{
            case .edit:if let e=item.entry {Editor(m:m,entry:e)}
            case .importCSV:if let batch=item.batch {ImportView(m:m,batch:batch,preview:item.preview)}
            case .undo:
                Heading("Undo the last import?","This restores the encrypted snapshot taken just before your import. Your source managers are unchanged.")
                HStack{Button("Cancel"){m.sheet=nil};Spacer();Button("Undo import"){m.undoImport()}.buttonStyle(PrimaryStyle(danger:true))}
            case .backup:
                Heading("Save your recovery key","Each encrypted backup has its own key. Write it down or store it offline, separately from the backup. A lost key cannot be reset.")
                Panel{
                    Text("Includes your passwords, private notes and local authenticator secrets. Excludes phone pairing, grants and activity.")
                    if showKey{Text(item.key ?? "").font(.system(size:16,weight:.medium,design:.monospaced)).textSelection(.enabled).privacySensitive()}
                    Button(showKey ? "Hide recovery key":"Show recovery key"){showKey.toggle()}.buttonStyle(SecondaryStyle())
                }
                Toggle("I’ve saved the matching key in a separate, safe place.",isOn:$savedKey)
                HStack{Button("Cancel"){m.sheet=nil};Spacer()
                    Button("Save encrypted backup…"){if let file=item.backup {m.finishBackup(file)}}.buttonStyle(PrimaryStyle()).disabled(!savedKey)}
            case .checkBackup:
                Heading("Check your backup","Use the matching offline key to test this file without restoring or changing your vault.")
                if let checked{
                    Panel{
                        Text("Verified  ·  \(checked.count) saved logins").font(.headline)
                        Text(checked.matches ? "The backup matches the portable contents of your vault." : "This file opens but its contents differ from your vault. Check its date or create a new backup.")
                        Text("Pairing, activity and approvals are excluded.").foregroundStyle(Ink.muted)
                    }
                    HStack{Spacer();Button("Done"){m.sheet=nil}.buttonStyle(PrimaryStyle())}
                }else{
                    SecureField("Offline recovery key",text:$recoverKey).textFieldStyle(.roundedBorder).privacySensitive()
                    HStack{
                        Button("Cancel"){m.sheet=nil;m.warning=nil};Spacer()
                        Button("Check backup"){
                            guard let data=item.backup,let r=m.records else{return}
                            defer{recoverKey=""}
                            do{checked=try VaultCipher.checkBackup(data,key:recoverKey,against:r);m.warning=nil}catch{m.show(error)}
                        }.buttonStyle(PrimaryStyle()).disabled(recoverKey.isEmpty)
                    }
                }
            case .recover:
                Heading("Restore an encrypted backup","Use the key that was issued with this file. Nothing is written until you create the new vault.")
                if let r=recovered{
                    Text("\(r.entries.count) logins found. You’ll need to confirm websites and pair your phone again.").font(.headline)
                }else{
                    SecureField("Offline recovery key",text:$recoverKey).textFieldStyle(.roundedBorder).privacySensitive()
                }
                HStack{
                    Button("Cancel"){m.sheet=nil};Spacer()
                    if let r=recovered {Button("Create restored vault"){m.unlock(r)}.buttonStyle(PrimaryStyle())}
                    else {Button("Check backup"){
                        guard let data=item.backup else{return}
                        do{recovered=try VaultCipher.recover(data,key:recoverKey);recoverKey="";m.warning=nil}catch{m.show(error)}
                    }.buttonStyle(PrimaryStyle())}
                }
            }
        }.frame(width:item.kind == .importCSV ? 805 : item.kind == .edit ? 600 : 545)
            .padding(24).background(Ink.base).foregroundStyle(Ink.text).tint(Ink.leaf)
    }
}

struct Editor:View{
    @ObservedObject var m:Model
    @State var draft:Entry
    @State private var confirmGenerate=false
    @State private var generated=false
    @State private var methods=false
    init(m:Model,entry:Entry){self.m=m;self._draft=State(initialValue:entry)}
    var validSite:Bool {draft.origin != nil && draft.origin != Practice.origin && Entry.safeLabel(draft.displayAlias) && !draft.password.isEmpty && !draft.archived}
    var body:some View{
        Heading(m.all.contains(where:{$0.id==draft.id}) ? "Edit login":"Add a login",methods ? "Choose the methods you use. Directions and notes stay on this Mac.":"Confirm the exact website before making this login available to Codex.")
        Picker("Details",selection:$methods){
            Text("Account").tag(false)
            Text("MFA & private notes").tag(true)
        }.pickerStyle(.segmented).labelsHidden()
        Form {
            if !methods {
            Section{
                TextField("Name",text:$draft.name,prompt:Text("Orchard Books"))
                TextField("Account alias",text:$draft.alias,prompt:Text("Studio · optional if the name is unique"))
                TextField("Sign-in URL",text:$draft.url,prompt:Text("https://…")).onChange(of:draft.url){_,_ in draft.verifiedSite=false}
                TextField("Username",text:$draft.username).textContentType(.username)
                HStack{
                    SecureField("Password",text:$draft.password).textContentType(.password).privacySensitive()
                    Button("Generate"){if draft.password.isEmpty{generate()}else{confirmGenerate=true}}
                        .confirmationDialog("Replace the password in this draft?",isPresented:$confirmGenerate){
                            Button("Generate replacement"){generate()};Button("Cancel",role:.cancel){}
                        }
                }
                if generated{Text("Generated a 24-character password. Saving it here won’t change your password on the website.").font(.caption)}
                TextField("Tags",text:$draft.tags,prompt:Text("Work, supplier"))
            }
            Section("Agent access"){
                if let label=draft.phoneLabel {
                    HStack {
                        Text("Ask on iPhone · \(label)")
                        Spacer()
                        Button("Remove from iPhone requests"){draft.clearPhoneReview()}
                    }
                    Text("Changing sign-in details removes this permission. Include the login again in Settings.").font(.caption).foregroundStyle(.secondary)
                }
                Toggle("I’ve checked this website and allow sign-in requests",isOn:$draft.verifiedSite).disabled(!validSite)
                Text(validSite ? "Exact destination  ·  "+(draft.origin ?? ""):"Use a complete HTTPS address, a password and a short public alias without an email address to enable requests.")
                    .font(.caption).foregroundStyle(.secondary)
                if m.records?.useExclusions==true{Toggle("Never allow agents to use this account",isOn:$draft.excluded)}
            }
            }else{
            Section("Two-factor authentication"){
                LazyVGrid(columns:[GridItem(.flexible(),alignment:.leading),GridItem(.flexible(),alignment:.leading)],alignment:.leading,spacing:9){
                    ForEach(Factor.allCases){factor in
                        Toggle(factor.label,isOn:Binding(get:{draft.factors.contains(factor)},set:{value in
                            draft.factors.removeAll(where:{$0==factor});if value{draft.factors.append(factor)}
                        })).toggleStyle(.checkbox)
                    }
                }
                if draft.factors.contains(.localCode){
                    SecureField("Local authenticator key",text:$draft.otpSecret,prompt:Text("Base32 key · private")).privacySensitive()
                    Text("Only use a key you enrol with the provider. Six digits, 30 seconds, SHA-1. Storing both factors on this Mac reduces their independence.").foregroundStyle(.secondary).font(.caption)
                }
                TextField("Where to find it",text:$draft.directions,prompt:Text("Phone → Authenticator → Studio"),axis:.vertical).lineLimit(2...5)
            }
            Section("Only on your Mac"){TextField("Private notes",text:$draft.notes,axis:.vertical).lineLimit(3...8)}
            }
        }.formStyle(.grouped).scrollContentBackground(.hidden).frame(height:384)
        HStack{
            Button("Cancel"){m.sheet=nil;m.warning=nil}.buttonStyle(SecondaryStyle()).keyboardShortcut(.cancelAction)
            Spacer()
            Button("Save login"){
                if !validSite {draft.verifiedSite=false}
                m.saveLogin(draft)
            }.buttonStyle(PrimaryStyle()).disabled(draft.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        }
    }
    private func generate(){draft.password=Entry.generatedPassword();generated=true}
}

