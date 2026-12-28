import SwiftUI
import VaultCore

private struct MenuRow:View {
    @State private var hover=false
    let title:String
    let icon:String
    var active=false
    var hint=""
    var dot=false
    var select:()->Void
    var body:some View{
        Button(action:select){
            HStack(spacing:10){
                Glyph(icon).foregroundStyle(active ? Ink.text:Ink.muted)
                Text(title).tracking(-0.12).lineLimit(1)
                Spacer(minLength:3)
                if dot {Circle().fill(Ink.leaf).frame(width:7,height:7)}
                if !hint.isEmpty{Text(hint).font(.system(size:11)).foregroundStyle(Ink.muted)}
            }
            .font(.system(size:14,weight:active ? .semibold:.regular))
            .foregroundStyle(active || hover ? Ink.text:Ink.secondary)
            .padding(.horizontal,10).frame(height:32)
            .background(active ? Ink.selected:hover ? Ink.hover:Color.clear,in:RoundedRectangle(cornerRadius:6))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{hover=$0}
    }
}
struct Home:View{
    @ObservedObject var m:Model
    @State private var collapsed=false
    @FocusState private var searching:Bool
    private var library:Bool {m.tab == .all || m.tab == .stars || m.tab == .archive || m.tab == .websites}
    func navigate(_ tab:Tab){m.tab=tab;m.selection=nil;m.query="";m.reveals=nil;searching=false}
    func item(_ tab:Tab,_ icon:String)->some View{
        MenuRow(title:tab.rawValue,icon:icon,active:tab==m.tab,hint:tab == .all ? "\(m.all.filter{!$0.archived}.count)":"",dot:tab == .requests && m.active != nil){navigate(tab)}
    }
    var side:some View{
        VStack(alignment:.leading,spacing:1){
            HStack{Spacer()
                Button{m.sheet=Modal(.edit,entry:Entry())}label:{Glyph("square-pen",17)}.buttonStyle(SecondaryStyle(flat:true)).help("New login  ⌘N").accessibilityLabel("New login")
            }.frame(height:47)
            HStack(spacing:9){Mark(size:25);Text("Local Vault").font(.system(size:14.5,weight:.semibold)).tracking(-0.2)}
                .padding(.leading,8).frame(height:37).padding(.bottom,12)
            MenuRow(title:"Search",icon:"search",hint:"⌘F"){
                if !library {navigate(.all)}
                searching=true
            }
            item(.all,"key-round");item(.stars,"star")
            if m.tab == .websites || m.all.contains(where:{!$0.archived && $0.phoneSignInURL==nil}) {
                item(.websites,"globe")
            }
            item(.archive,"archive")
            Text("Agent access").font(.system(size:12,weight:.medium)).foregroundStyle(Ink.muted).padding(.horizontal,10).padding(.top,24).padding(.bottom,7)
            MenuRow(title:"Sign-in requests",icon:"shield-check",active:m.tab == .requests,dot:m.active != nil){navigate(.requests)}
            item(.activity,"clock")
            Spacer(minLength:14)
            MenuRow(title:m.online ? "Away mode on":"Away mode off",icon:"smartphone",dot:m.online){navigate(.settings)}
            Rule().padding(.vertical,7)
            MenuRow(title:"Import",icon:"upload",active:m.tab == .transfer,hint:"⌘I",dot:m.transferState == .mounted){navigate(.transfer)}
            item(.settings,"settings")
            MenuRow(title:"Lock editor",icon:"lock-keyhole",hint:"⌘L"){m.lock()}
        }.padding(.horizontal,9).padding(.bottom,12).background(Ink.pane)
    }
    var top:some View{
        HStack(spacing:9){
            Button{collapsed.toggle()}label:{Glyph("panel-left",16)}.buttonStyle(SecondaryStyle(flat:true)).help("Toggle sidebar").accessibilityLabel("Toggle sidebar")
            Text("Local Vault").foregroundStyle(Ink.muted)
            Text("/").foregroundStyle(Ink.faint)
            Text(m.tab == .requests ? "Sign-in requests":m.tab.rawValue).lineLimit(1)
            Spacer()
            if m.transferState == .mounted && m.tab != .transfer {
                Button{navigate(.transfer)}label:{CapsuleLabel(text:"Exports mounted")}.buttonStyle(.plain)
            }else if m.active != nil && m.tab != .requests {
                Button{navigate(.requests)}label:{CapsuleLabel(text:m.active?.phase=="pending" ? "Sign-in request":"Task active")}.buttonStyle(.plain)
            }else{
                HStack(spacing:4){Glyph("check",13);Text("Saved locally")}.foregroundStyle(Ink.muted).font(.system(size:12))
            }
            if library{
                if m.canUndo{Button("Undo import"){m.sheet=Modal(.undo)}.buttonStyle(SecondaryStyle(flat:true))}
                Button{m.sheet=Modal(.edit,entry:Entry())}label:{HStack(spacing:6){Glyph("plus",15);Text("Add login")}}.buttonStyle(PrimaryStyle())
            }
            if collapsed {Button{m.lock()}label:{Glyph("lock",16)}.buttonStyle(SecondaryStyle(flat:true)).accessibilityLabel("Lock editor")}
        }.font(.system(size:13.5)).padding(.leading,collapsed ? 86:13).padding(.trailing,17).frame(height:49)
    }
    var body:some View{
        GeometryReader {geo in
            HStack(spacing:0){
                if !collapsed{
                    side.frame(width:min(246,max(212,geo.size.width*0.20)))
                    Rectangle().fill(Ink.line).frame(width:1)
                }
                VStack(alignment:.leading,spacing:0){
                    top
                    if m.warning != nil || m.notice != nil {Feedback(m:m).padding(.horizontal,22).padding(.bottom,11)}
                    switch m.tab{
                    case .all,.stars,.archive,.websites: LibraryView(m:m,searching:$searching)
                    case .settings: Preferences(m:m).padding(.top,26).frame(maxWidth:895).frame(maxWidth:.infinity)
                    case .activity: AuditView(m:m).padding(.top,26).frame(maxWidth:895).frame(maxWidth:.infinity)
                    case .requests: Requests(m:m).padding(.top,26).frame(maxWidth:845).frame(maxWidth:.infinity)
                    case .transfer: TransferView(m:m).frame(maxWidth:895).frame(maxWidth:.infinity)
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            }
        }.ignoresSafeArea(.container,edges:.top)
        .background{
            Button("Find login"){if !library{navigate(.all)};searching=true}.keyboardShortcut("f").opacity(0).accessibilityHidden(true)
        }
    }
}
private struct LoginRow:View{
    let entry:Entry
    let selected:Bool
    let action:()->Void
    @State var hover=false
    var body:some View{
        Button(action:action){
            HStack(spacing:10){
                Glyph(entry.archived ? "archive":"key-round").foregroundStyle(selected ? Ink.leaf:Ink.muted)
                VStack(alignment:.leading,spacing:4){
                    Text(entry.title).font(.system(size:14,weight:.medium)).lineLimit(1).foregroundStyle(Ink.text)
                    Text(entry.phoneLabel ?? (entry.alias.isEmpty ? (entry.origin.map{String($0.dropFirst(8))} ?? "Private login") : entry.alias)).font(.system(size:12)).foregroundStyle(Ink.muted).lineLimit(1)
                }
                Spacer(minLength:2)
                if entry.favourite{Image(systemName:"star.fill").font(.system(size:12)).foregroundStyle(Ink.gold)}
            }.padding(.horizontal,10).frame(height:53).contentShape(Rectangle())
                .background(selected ? Ink.mint:hover ? Ink.hover:Color.clear,in:RoundedRectangle(cornerRadius:6))
        }.buttonStyle(.plain).onHover{hover=$0}
    }
}
struct LibraryView:View {
    @ObservedObject var m:Model
    var searching:FocusState<Bool>.Binding
    var body:some View{
        let entries=m.shown
        let current=entries.first(where:{$0.id==m.selection}) ?? entries.first
        if m.all.isEmpty && m.tab == .all {
            WelcomeView(m:m)
        }else{
            HStack(alignment:.top,spacing:0){
                VStack(alignment:.leading,spacing:10){
                    Text(m.tab.rawValue).font(.system(size:24,weight:.bold)).tracking(-0.75).padding(.horizontal,8).padding(.top,13)
                    HStack(spacing:7){
                        Glyph("search",15).foregroundStyle(Ink.muted)
                        TextField("Search logins",text:$m.query).textFieldStyle(.plain).focused(searching)
                        if !m.query.isEmpty{Button{m.query=""}label:{Glyph("circle-x",14)}.buttonStyle(.plain).accessibilityLabel("Clear search")}
                    }.padding(.horizontal,9).frame(height:32)
                        .overlay(RoundedRectangle(cornerRadius:7).stroke(searching.wrappedValue ? Ink.leaf:Ink.line))
                        .padding(.horizontal,7).padding(.vertical,4)
                    ScrollView{
                        LazyVStack(spacing:2){
                            ForEach(entries){e in
                                LoginRow(entry:e,selected:current?.id==e.id){m.selection=e.id;m.reveals=nil}
                            }
                        }
                    }
                }.padding(.horizontal,11).frame(width:255)
                Rectangle().fill(Ink.line).frame(width:1)
                ScrollView{
                    if let current {
                        LoginCard(m:m,entry:current).frame(maxWidth:730,alignment:.leading).padding(.horizontal,32).padding(.top,23).padding(.bottom,42).id(current.id)
                    }else{
                        VStack(spacing:11){
                            Glyph(m.tab == .archive ? "archive":"search",26).foregroundStyle(Ink.muted)
                            Text(!m.query.isEmpty ? "No matching logins":m.tab == .stars ? "No favourites yet":m.tab == .websites ? "All websites supplied":"No archived logins").font(.system(size:17,weight:.semibold))
                            if !m.query.isEmpty{Button("Clear search"){m.query=""}.buttonStyle(SecondaryStyle())}
                        }.padding(.top,145)
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
    }
}

struct LoginCard:View{
    @ObservedObject var m:Model
    let entry:Entry
    func field<Content:View>(_ icon:String,_ title:String,@ViewBuilder _ content:()->Content)->some View{
        HStack(alignment:.center,spacing:9){
            HStack(spacing:8){Glyph(icon,15);Text(title).font(.system(size:13.5))}
                .frame(width:112,alignment:.leading).foregroundStyle(Ink.muted)
            content()
            if icon != "key-round" {Spacer(minLength:0)}
        }.frame(minHeight:33)
    }
    var body:some View{
        let eligible=entry.eligible && !(entry.excluded && m.records?.useExclusions==true)
        VStack(alignment:.leading,spacing:19){
            HStack(spacing:7){
                Text(entry.title).font(.system(size:30,weight:.bold)).tracking(-0.95).lineLimit(2)
                Spacer()
                Button{var e=entry;e.favourite.toggle();m.saveLogin(e)}label:{
                    if entry.favourite{Image(systemName:"star.fill").foregroundStyle(Ink.gold)}
                    else{Glyph("star",16)}
                }.buttonStyle(SecondaryStyle(flat:true)).accessibilityLabel("Toggle favourite")
                Button("Edit"){m.fresh("Edit this login"){m.sheet=Modal(.edit,entry:entry)}}.buttonStyle(SecondaryStyle())
            }
            VStack(alignment:.leading,spacing:5){
                field("globe","Website"){Text(entry.origin.map{String($0.dropFirst(8))} ?? "Unconfirmed").lineLimit(3)}
                field("user-round",entry.phoneLabel==nil ? "Account":"iPhone label"){Text(entry.phoneLabel ?? entry.displayAlias).lineLimit(2)}
                field("at-sign","Username"){Text(entry.username.isEmpty ? "None":entry.username).lineLimit(3).privacySensitive()}
                field("key-round","Password"){
                    Text(m.reveals==entry.id ? entry.password:"••••••••••••").font(.system(.body,design:.monospaced)).privacySensitive().lineLimit(3)
                    Spacer(minLength:3)
                    Button{m.reveal(entry)}label:{Glyph(m.reveals==entry.id ? "eye-off":"eye")}.buttonStyle(SecondaryStyle(flat:true)).accessibilityLabel("Temporarily reveal password").help("Show for 12 seconds")
                    Button{m.copyPassword(entry)}label:{Glyph("copy")}.buttonStyle(SecondaryStyle(flat:true)).accessibilityLabel("Copy password").help("Copy for 20 seconds")
                }
                field("shield-check","Agent access"){
                    CapsuleLabel(text:eligible ? "Approval required":entry.phoneLabel != nil ? "Ask on iPhone":"Private",good:eligible || entry.phoneLabel != nil)
                }
                if !entry.tags.isEmpty {field("tag","Tags"){Text(entry.tags).font(.system(size:13)).foregroundStyle(Ink.secondary)}}
            }
            if entry.phoneLabel != nil {
                Text("Match this label on your iPhone. Check the website and task each time. Remove this login from requests in Edit.")
                    .foregroundStyle(Ink.secondary).font(.system(size:13))
            }else if !entry.verifiedSite && !entry.archived {
                Text(entry.phoneSignInURL==nil ? "Choose Edit to supply the official HTTPS sign-in page, if one exists. The app never guesses a website." : "Confirm this website in Edit or include it in iPhone approvals in Settings.")
                    .foregroundStyle(Ink.secondary).font(.system(size:13))
            }
            Rule()
            VStack(alignment:.leading,spacing:11){
                Text("Two-factor authentication").font(.system(size:19,weight:.semibold)).tracking(-0.4)
                Text(entry.factors.isEmpty ? "No method saved":entry.factors.map(\.label).joined(separator:" · ")).foregroundStyle(Ink.secondary)
                if !entry.directions.isEmpty{
                    HStack(alignment:.top,spacing:10){
                        Glyph("smartphone",16).foregroundStyle(Ink.muted)
                        Text(entry.directions).privacySensitive().textSelection(.disabled).lineSpacing(3)
                    }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(Ink.subtle,in:RoundedRectangle(cornerRadius:7))
                }
            }
            if !entry.notes.isEmpty{
                VStack(alignment:.leading,spacing:9){
                    Text("Private notes").font(.system(size:19,weight:.semibold)).tracking(-0.4)
                    Text(entry.notes).lineSpacing(3).privacySensitive()
                }.padding(.top,5)
            }
            Rule()
            HStack{
                Text("Updated "+entry.modified.formatted(date:.abbreviated,time:.omitted)).font(.system(size:12)).foregroundStyle(Ink.muted)
                Spacer()
                Button(entry.archived ? "Restore login":"Archive login"){
                    var copy=entry;copy.archived.toggle();copy.verifiedSite=false;m.saveLogin(copy)
                }.buttonStyle(SecondaryStyle(flat:true))
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}
struct AuditView:View{
    @ObservedObject var m:Model
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:20){
                Heading("Activity","The last 250 events. Task text, passwords, codes and site content stay out of this log.")
                Panel {
                    if m.records?.history.isEmpty != false {Text("No activity yet.").foregroundStyle(.secondary)}
                    ForEach(m.records?.history ?? []){event in
                        HStack{
                            Image(systemName:"clock").foregroundStyle(.secondary)
                            Text(event.event)
                            if let id=event.entryID,let e=m.all.first(where:{$0.id==id}){Text(e.displayAlias).foregroundStyle(.secondary).lineLimit(1)}
                            Spacer()
                            Text(event.date.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)
                        };Divider()
                    }
                }
            }.padding(.horizontal,28).padding(.bottom,30)
        }
    }
}


