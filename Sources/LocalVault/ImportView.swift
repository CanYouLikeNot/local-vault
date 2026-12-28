import SwiftUI
import VaultCore

struct ImportView:View {
    @ObservedObject var m:Model
    let batch:ImportBatch
    @State private var maps:[ColumnMap]
    @State private var plan:ImportPlan?
    @State private var trust=false
    @State private var confirm=false
    @State private var filter:ImportKind?
    @State private var reviewed=false
    @State private var file=0
    @State private var scope = -1
    @State private var omit=false
    @State private var working:UUID?
    @State private var showAccounts=false
    @State private var originalHeaders=false
    @MainActor init(m:Model,batch:ImportBatch,preview:ImportPlan?){
        self.m=m;self.batch=batch
        _maps=State(initialValue:batch.mappings)
        _plan=State(initialValue:preview)
        _file=State(initialValue:batch.tables.firstIndex(where:{!$0.automatic}) ?? 0)
    }
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            Heading(plan == nil ? "Check the columns" : "Review \(batch.total) records",
                    batch.source+"  ·  Passwords, notes and authenticator keys stay hidden.")
            if let p=plan {review(p)}else{mapping}
            footer
        }.privacySensitive()
    }
    private func review(_ p:ImportPlan)->some View{
        VStack(alignment:.leading,spacing:12){
            HStack(spacing:12){
                ForEach(ImportKind.allCases,id:\.self){kind in
                    Button{filter=filter==kind ? nil:kind}label:{
                        VStack(alignment:.leading,spacing:4){
                            Text("\(p.rows.lazy.filter{(scope<0 || $0.file==scope) && $0.kind==kind}.count)").font(.title2.bold())
                            Text(kind.rawValue).font(.callout)
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(12)
                            .background((kind == .new || kind == .duplicate ? Ink.leaf : Color.orange).opacity(0.10),in:RoundedRectangle(cornerRadius:10))
                            .overlay(RoundedRectangle(cornerRadius:10).stroke(filter==kind ? Ink.leaf:Color.clear,lineWidth:1.5))
                    }.buttonStyle(.plain).accessibilityHint("Filter the review by this category")
                }
            }
            HStack(spacing:14){
                if batch.tables.count>1 {
                    Picker("Source file",selection:$scope){
                        Text("All \(batch.tables.count) files").tag(-1)
                        ForEach(batch.tables.indices,id:\.self){i in Text(batch.label(i)).tag(i)}
                    }.labelsHidden().frame(width:236)
                }
                if scope>=0 || filter != nil {
                    Button("Clear filters"){filter=nil;scope = -1}.buttonStyle(.link)
                }else{
                    Text("Choose a count to filter the list.").font(.caption).foregroundStyle(Ink.secondary)
                }
                Spacer()
                if scope == -1 && (filter == nil || filter == .conflict) && p.undecidedVersions>0 {
                    Button("Keep \(p.undecidedVersions) separately") {
                        plan?.keepUndecidedVersions()
                        reviewed=false
                        trust=false
                    }.buttonStyle(.link)
                    .help("Add all undecided versions as separate private logins. Existing choices are unchanged. Review before saving.")
                }
                Toggle("Show usernames",isOn:$showAccounts).toggleStyle(.checkbox).font(.callout)
            }
            let indices=p.rows.indices.filter{(scope<0 || p.rows[$0].file==scope) && (filter == nil || p.rows[$0].kind==filter)}
            ScrollView {
                LazyVStack(alignment:.leading,spacing:0){
                    if indices.isEmpty {
                        Text(batch.total==0 ? "These exports have headings but no login rows." : "No records match these filters.").foregroundStyle(Ink.muted).padding()
                    }
                    ForEach(indices,id:\.self){i in row(p.rows[i],index:i);Rule()}
                }.padding(.horizontal,14)
            }.frame(height:191).background(Ink.pane,in:RoundedRectangle(cornerRadius:10))
            if batch.hasAuthenticator || p.ignoredByFile.contains(where:{!$0.isEmpty}){
                Text(omittedText(p)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Toggle("Allow requests for new HTTPS sites I’ve checked. Each sign-in still needs approval.",isOn:Binding(get:{trust},set:{trust=$0;reviewed=false}))
                .disabled(p.count(.new)==0)
            Toggle("I’ve checked the changes and omitted fields across all selected files.",isOn:$reviewed)
        }
    }
    private func row(_ row:ImportRow,index:Int)->some View{
        HStack(spacing:12){
            VStack(alignment:.leading,spacing:3){
                if batch.tables.count>1 {Text("File \(row.file+1)").font(.caption.weight(.medium))}
                Text("Row \(row.number)").font(.caption.monospacedDigit()).foregroundStyle(Ink.secondary)
            }.frame(width:65,alignment:.leading).help(batch.label(row.file))
            VStack(alignment:.leading,spacing:4){
                Text(row.candidate?.title ?? row.kind.rawValue).fontWeight(.medium).lineLimit(1)
                Text(showAccounts ? row.candidate?.username ?? "—":row.candidate?.origin ?? "Source record")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }.frame(width:219,alignment:.leading)
            Text(row.reason).font(.callout).lineLimit(3)
            Spacer(minLength:2)
            Picker("Decision",selection:Binding(get:{plan?.rows[index].choice ?? .skip},set:{plan?.rows[index].choice=$0;reviewed=false})){
                ForEach(row.options,id:\.self){x in Text(x.rawValue).tag(x)}
            }.labelsHidden().frame(width:154).disabled(row.options.count==1)
        }.padding(.vertical,8)
    }
    private func omittedText(_ p:ImportPlan)->String{
        if batch.hasAuthenticator {
            return omit ? "Authenticator keys are excluded. Set up MFA separately for these accounts." : "Rows with authenticator keys are skipped. Choose Check columns to import just their login details."
        }
        if scope>=0 || batch.tables.count==1 {
            let fields=p.ignoredByFile[max(0,scope)].map{String($0+1)}.joined(separator:", ")
            return fields.isEmpty ? "All columns mapped for this file." : "Unmapped columns  ·  "+fields+". These fields stay in the source manager."
        }
        return "Some columns are omitted. Select a file to see which ones."
    }
    private var mapping:some View {
        VStack(alignment:.leading,spacing:15){
            if batch.tables.count>1 {
                Picker("File",selection:$file){
                    ForEach(batch.tables.indices,id:\.self){i in
                        Text(batch.label(i)+(maps[i].valid(batch.tables[i]) ? "" : " · Check fields")).tag(i)
                    }
                }.frame(maxWidth:470,alignment:.leading)
            }
            Text("\(batch.tables[file].detectedSource)  ·  \(batch.tables[file].rows.count) records")
                .font(.callout).foregroundStyle(Ink.secondary)
            Grid(alignment:.leading,horizontalSpacing:14,verticalSpacing:14){
                GridRow{column("Name",$maps[file].name);column("Sign-in URL",$maps[file].url)}
                GridRow{column("Username",$maps[file].username);column("Password",$maps[file].password)}
                GridRow{column("Private note",$maps[file].notes);column("MFA instructions",$maps[file].privateMFA)}
            }.padding(18).background(Ink.pane,in:RoundedRectangle(cornerRadius:14))
            Text("Use each column once. Check every file. If the first row is a login, cancel and export again with headings.").foregroundStyle(Ink.secondary)
            Toggle("Show original headings on this Mac. Only do this if the first row contains no secrets.",isOn:$originalHeaders)
            if batch.hasAuthenticator{
                Toggle("Include login details from rows with a separate authenticator key. Leave the key behind.",isOn:$omit)
                Text("Applies to all selected files. You’ll still need the original MFA method. These logins stay private.").font(.callout).foregroundStyle(Ink.secondary)
            }
        }.disabled(working != nil)
    }
    private var footer:some View{
        HStack{
            Button("Cancel"){working=nil;m.sheet=nil;m.warning=nil}.buttonStyle(SecondaryStyle()).keyboardShortcut(.cancelAction)
            if plan != nil {
                Button("Check columns"){plan=nil;reviewed=false;filter=nil;trust=false;scope = -1;showAccounts=false;m.warning=nil}
                    .buttonStyle(SecondaryStyle()).help("Return to mapping and reset review choices")
            }
            Spacer()
            if let p=plan{
                if filter != nil || scope >= 0 {Text("Total across all files").font(.caption).foregroundStyle(Ink.muted)}
                Button("Confirm \(p.accepted) changes…"){confirm=true}.buttonStyle(PrimaryStyle()).disabled(!reviewed || p.accepted==0)
                    .confirmationDialog("Save \(p.accepted) changes and leave \(p.rows.count-p.accepted) rows unchanged?",isPresented:$confirm){
                        Button("Save reviewed changes"){m.applyImport(p,verify:trust)}
                        Button("Cancel",role:.cancel){}
                    }message:{
                        Text("This includes all selected files, even filtered rows. Updates replace selected fields. An encrypted snapshot is made first. Undo is available until the next vault change.")
                    }
            }else{
                if working != nil {ProgressView().controlSize(.small)}
                Button("Preview import"){prepare()}.buttonStyle(PrimaryStyle()).disabled(working != nil || !maps.indices.allSatisfy{maps[$0].valid(batch.tables[$0])})
            }
        }
    }
    private func prepare(){
        guard let current=m.records,working==nil else{return}
        let token=UUID(),b=batch,mapping=maps,omitting=omit,modal=m.sheet?.id
        working=token
        DispatchQueue.global(qos:.userInitiated).async {
            let result=Result{try ImportPlan(b,mappings:mapping,current:current,omitAuthenticator:omitting)}
            DispatchQueue.main.async {
                guard working==token,m.sheet?.id==modal else{return}
                working=nil
                guard m.records?.revision==current.revision else{m.show(VaultFailure.stale);return}
                do{plan=try result.get();m.warning=nil}catch{m.show(error)}
            }
        }
    }
    private func column(_ label:String,_ value:Binding<Int>)->some View{
        let table=batch.tables[file]
        return Picker(label,selection:value){
            Text("Not mapped").tag(-1)
            ForEach(table.header.indices.filter{!maps[file].sensitive.contains($0)},id:\.self){i in
                Text("\(i+1)  ·  \(heading(table,i))").tag(i)
            }
        }.frame(width:350)
    }
    private func heading(_ table:CSVTable,_ i:Int)->String{
        if originalHeaders{return table.header[i]}
        let suggested=table.suggested
        for (index,title) in [(suggested.name,"Name"),(suggested.username,"Username"),(suggested.password,"Password"),(suggested.url,"Sign-in URL"),(suggested.notes,"Private note"),(suggested.privateMFA,"MFA instructions")]{
            if i==index{return title}
        }
        return "Column \(i+1)"
    }
}
