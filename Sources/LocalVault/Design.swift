import SwiftUI
import AppKit
import VaultCore

// The same light and dark colour pairs as the Folio desktop shell.
enum Ink {
    static func value(_ hex:Int) -> NSColor {
        NSColor(srgbRed:CGFloat((hex>>16)&255)/255,green:CGFloat((hex>>8)&255)/255,blue:CGFloat(hex&255)/255,alpha:1)
    }
    static func adaptive(_ light:Int,_ dark:Int)->Color {
        Color(nsColor:NSColor(name:nil){ app in
            value(app.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? dark:light)
        })
    }
    static let base=adaptive(0xffffff,0x1e1f21)
    static let pane=adaptive(0xf8f8f6,0x191a1c)
    static let subtle=adaptive(0xf4f4f1,0x26282a)
    static let text=adaptive(0x262825,0xeeefec)
    static let secondary=adaptive(0x585b58,0xcbcdca)
    static let muted=adaptive(0x797c79,0x9ea2a3)
    static let faint=adaptive(0xa5a7a2,0x777c7f)
    static let line=adaptive(0xe8e9e5,0x343638)
    static let leaf=adaptive(0x237c70,0x8dd0be)
    static let mint=adaptive(0xe5f1ee,0x22423f)
    static let danger=adaptive(0xb8493e,0xff998d)
    static let selected=adaptive(0xe6e6e4,0x2f3031)
    static let hover=adaptive(0xeeeeeb,0x27282a)
    static let hero=adaptive(0xf3f4ee,0x253132)
    static let heroText=adaptive(0x1c3436,0xedf5f0)
    static let deep=adaptive(0x213e3f,0x458976)
    static let button=Color(nsColor:value(0x26766b))
    static let press=Color(nsColor:value(0x1d655c))
    static let brand=Color(nsColor:value(0x173a3e))
    static let gold=Color(nsColor:value(0xe6ba7c))
}
enum Illustration {
    static let assets=Bundle.main.resourceURL!.appendingPathComponent("Assets")
    static let coast=NSImage(contentsOf:assets.appendingPathComponent("coast.svg"))
    private static let cache=NSCache<NSString,NSImage>()
    static func symbol(_ name:String)->NSImage? {
        if let image=cache.object(forKey:name as NSString){return image}
        let url=assets.appendingPathComponent("Symbols").appendingPathComponent(name+".svg")
        guard let image=NSImage(contentsOf:url) else {return nil}
        image.isTemplate=true
        cache.setObject(image,forKey:name as NSString)
        return image
    }
}
struct Glyph:View{
    let name:String
    let size:CGFloat
    init(_ name:String,_ size:CGFloat=16){self.name=name;self.size=size}
    var body:some View {
        Group {
            if let image=Illustration.symbol(name){Image(nsImage:image).renderingMode(.template).resizable().interpolation(.high)}
            else {Image(systemName:"circle").resizable()}
        }.frame(width:size,height:size).accessibilityHidden(true)
    }
}
struct Rule:View {
    var body:some View { Rectangle().fill(Ink.line).frame(height:1).accessibilityHidden(true) }
}
struct Mark:View{
    var size:Double=26
    var body:some View{
        ZStack{
            RoundedRectangle(cornerRadius:size*0.24).fill(LinearGradient(colors:[Color(nsColor:Ink.value(0x284f4f)),Color(nsColor:Ink.value(0x102d34))],startPoint:.topLeading,endPoint:.bottomTrailing))
            Image(systemName:"lock.fill").symbolRenderingMode(.palette).font(.system(size:size*0.57,weight:.semibold)).foregroundStyle(Color(nsColor:Ink.value(0xfbf8ec)),Ink.gold)
        }.frame(width:size,height:size).accessibilityHidden(true)
    }
}
private struct SmallButton: View {
    @Environment(\.isEnabled) var enabled
    @State private var hover=false
    let c:ButtonStyle.Configuration
    let fill:Color?
    var flat=false
    var body:some View{
        c.label.font(.system(size:13,weight:.medium)).lineLimit(1)
            .foregroundStyle(fill != nil ? Color.white:(hover ? Ink.text:Ink.secondary))
            .padding(.horizontal,flat ? 6:10).frame(minHeight:31)
            .background(fill ?? (hover ? Ink.hover:flat ? Color.clear:Ink.base),in:RoundedRectangle(cornerRadius:6))
            .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(fill==nil && !flat ? Ink.line:Color.clear))
            .contentShape(Rectangle()).onHover {hover=$0}
            .opacity(!enabled ? 0.42:c.isPressed ? 0.68:1)
            .brightness(enabled && hover && fill != nil ? -0.045:0)
    }
}
struct PrimaryStyle:ButtonStyle{
    var danger=false
    var deep=false
    func makeBody(configuration:Configuration)->some View{
        SmallButton(c:configuration,fill:danger ? Color(nsColor:Ink.value(0xb8493e)):deep ? Ink.deep:Ink.button)
    }
}
struct SecondaryStyle:ButtonStyle {
    var flat=false
    func makeBody(configuration:Configuration)->some View{SmallButton(c:configuration,fill:nil,flat:flat)}
}
struct CapsuleLabel:View {
    let text:String
    var good=true
    var body:some View{
        HStack(spacing:6){
            Circle().fill(good ? Ink.leaf:Ink.muted).frame(width:7,height:7)
            Text(text).font(.system(size:12,weight:.medium))
        }.foregroundStyle(good ? Ink.leaf:Ink.secondary).padding(.horizontal,8).frame(height:22)
            .background(good ? Ink.mint:Ink.subtle,in:Capsule())
    }
}
struct Panel<Content:View>:View{
    let content:Content
    init(@ViewBuilder _ content:()->Content){self.content=content()}
    var body:some View{
        VStack(alignment:.leading,spacing:14){content}.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,16).padding(.horizontal,18)
            .background(Ink.base,in:RoundedRectangle(cornerRadius:9)).overlay(RoundedRectangle(cornerRadius:9).stroke(Ink.line))
    }
}
struct Overline:View{
    let text:String
    init(_ text:String){self.text=text}
    var body:some View { Text(text).font(.system(size:13,weight:.medium)).foregroundStyle(Ink.muted) }
}
struct Heading:View{
    let title:String
    let intro:String
    init(_ title:String,_ intro:String){self.title=title;self.intro=intro}
    var body:some View{
        VStack(alignment:.leading,spacing:9){
            Text(title).font(.system(size:30,weight:.bold)).tracking(-0.95).foregroundStyle(Ink.text)
            if !intro.isEmpty{Text(intro).foregroundStyle(Ink.secondary).font(.system(size:14)).lineSpacing(2).fixedSize(horizontal:false,vertical:true)}
        }
    }
}
struct SettingLine<Content:View>:View{
    let title:String,detail:String
    let content:Content
    init(_ title:String,_ detail:String="",@ViewBuilder content:()->Content){self.title=title;self.detail=detail;self.content=content()}
    var body:some View{
        HStack(alignment:.center,spacing:16){
            VStack(alignment:.leading,spacing:5){
                Text(title).font(.system(size:14,weight:.medium))
                if !detail.isEmpty{Text(detail).font(.system(size:13)).lineSpacing(2).foregroundStyle(Ink.secondary).fixedSize(horizontal:false,vertical:true)}
            }
            Spacer(minLength:8);content
        }
    }
}
struct Banner:View {
    let text:String
    let error:Bool
    var onClose:()->Void
    var body:some View {
        HStack(spacing:10){
            Glyph(error ? "circle-x":"circle-check").foregroundStyle(error ? Ink.danger:Ink.leaf)
            Text(text).font(.system(size:13)).fixedSize(horizontal:false,vertical:true);Spacer()
            Button(action:onClose){Image(systemName:"xmark")}.buttonStyle(.plain).accessibilityLabel("Dismiss")
        }.padding(11).background(error ? Ink.danger.opacity(0.09):Ink.mint,in:RoundedRectangle(cornerRadius:7))
    }
}
struct Feedback:View{
    @ObservedObject var m:Model
    var body:some View{
        if let warning=m.warning {Banner(text:warning,error:true){m.warning=nil}}
        else if let notice=m.notice {Banner(text:notice,error:false){m.notice=nil}}
    }
}
struct CheckingOwner:ViewModifier{
    @ObservedObject var m:Model
    func body(content:Content)->some View{
        content.disabled(m.checking != nil || m.reviewID != nil)
            .overlay{
                if m.reviewID != nil {
                    ZStack{
                        Ink.base.opacity(0.94).ignoresSafeArea()
                        VStack(spacing:14){
                            ProgressView().controlSize(.small)
                            Text("Checking your exports for duplicates…").font(.headline)
                            Button("Cancel review"){m.cancelReading()}.buttonStyle(SecondaryStyle()).keyboardShortcut(.cancelAction)
                        }
                    }
                }else if let reason=m.checking {
                    ZStack {
                        Ink.base.opacity(0.88).ignoresSafeArea()
                        VStack(spacing:10){
                            Image(systemName:"touchid").font(.system(size:31)).foregroundStyle(Ink.leaf)
                            Text(reason).font(.system(size:17,weight:.semibold)).multilineTextAlignment(.center).lineLimit(2)
                            Text("Use Touch ID or your Mac password in the Local Vault prompt. This request expires after 90 seconds.")
                                .font(.system(size:13)).foregroundStyle(Ink.secondary).multilineTextAlignment(.center)
                            Button("Cancel verification"){m.cancelCheck()}.buttonStyle(SecondaryStyle()).keyboardShortcut(.cancelAction)
                        }.frame(maxWidth:355).padding(19).background(Ink.base,in:RoundedRectangle(cornerRadius:13))
                    }.privacySensitive()
                }
            }
    }
}
struct RootView:View{
    @ObservedObject var m:Model
    var body:some View{
        Group{if m.isOpen {Home(m:m)}else{LockedView(m:m)}}
        .background(Ink.base)
        .font(.system(size:14)).foregroundStyle(Ink.text)
        .tint(Ink.leaf)
        .modifier(CheckingOwner(m:m))
        .sheet(item:$m.sheet){modal in
            ModalView(m:m,item:modal).modifier(CheckingOwner(m:m)).interactiveDismissDisabled()
        }
        .id(m.epoch)
    }
}

struct VaultHero<Actions:View>:View{
    @Environment(\.colorScheme) var scheme
    let title:String
    let subtitle:String
    let actions:Actions
    init(_ title:String,_ subtitle:String,@ViewBuilder _ actions:()->Actions){
        self.title=title;self.subtitle=subtitle;self.actions=actions()
    }
    var body:some View{
        VStack(alignment:.leading,spacing:0){
            Text(subtitle).font(.system(size:13.5,weight:.medium)).foregroundStyle(Ink.heroText.opacity(0.78))
            Text(title).font(.system(size:33,weight:.bold)).tracking(-1.05).foregroundStyle(Ink.heroText).padding(.top,7)
            HStack(spacing:9){actions}.padding(.top,23)
        }.frame(maxWidth:.infinity,minHeight:120,alignment:.leading).padding(.horizontal,33).padding(.vertical,30)
        .background {
            GeometryReader { g in
                ZStack(alignment:.trailing){
                    Ink.hero
                    if let image=Illustration.coast {
                        Image(nsImage:image).resizable().scaledToFill().frame(width:g.size.width*0.68,height:g.size.height)
                            .clipped().brightness(scheme == .dark ? -0.20:0).saturation(scheme == .dark ? 0.80:1)
                            .mask(LinearGradient(stops:[.init(color:.clear,location:0.03),.init(color:.black.opacity(0.17),location:0.20),.init(color:.black,location:0.53)],startPoint:.leading,endPoint:.trailing))
                    }
                }
            }
        }.clipShape(RoundedRectangle(cornerRadius:14))
    }
}
struct LockedView:View{
    @ObservedObject var m:Model
    var body:some View{
        VStack(alignment:.leading,spacing:0){
            HStack(spacing:9){
                Mark(size:23)
                Text("Local Vault").font(.system(size:14,weight:.semibold))
                Text("/").foregroundStyle(Ink.faint)
                Text(m.exists ? "Locked":"Set up").foregroundStyle(Ink.muted)
                Spacer()
                Glyph("hard-drive",14).foregroundStyle(Ink.muted)
                Text("On this Mac").foregroundStyle(Ink.muted).font(.system(size:12))
            }.padding(.leading,92).padding(.trailing,22).frame(height:49)
            ScrollView{
                VStack(alignment:.leading,spacing:24){
                    VaultHero(m.exists ? "Vault locked":"Set up your vault",m.exists ? "Use Touch ID or your Mac password":"Private passwords for you and your tasks"){
                        if !m.unsafeBuild {
                            Button{m.unlock()}label:{
                                HStack(spacing:7){Image(systemName:"touchid");Text(m.exists ? "Unlock Local Vault":"Create local vault")}
                            }.buttonStyle(PrimaryStyle(deep:true)).keyboardShortcut(.defaultAction)
                            if !m.exists {Button("Restore backup…"){m.restoreFile()}.buttonStyle(SecondaryStyle())}
                        }
                    }
                    Feedback(m:m)
                    if m.transferState == .mounted || m.transferState == .uncertain {
                        Label("Temporary exports may still be accessible. Unlock and check Import before leaving this Mac.",systemImage:"exclamationmark.triangle")
                            .font(.callout).foregroundStyle(Ink.danger)
                    }
                    if m.active != nil {
                        HStack{CapsuleLabel(text:m.active?.away==true ? "Task on paired iPhone":"A sign-in needs your approval")
                            Spacer();Button("Stop request"){m.end("denied")}.buttonStyle(SecondaryStyle())}
                    }
                    if m.exists {
                        VStack(alignment:.leading,spacing:15){
                            HStack(spacing:10){Glyph("smartphone",18).foregroundStyle(Ink.muted);Text("iPhone approvals").font(.system(size:16,weight:.semibold));Spacer()
                                CapsuleLabel(text:m.online ? "Away mode on":"Away mode off",good:m.online)
                            }
                            Rule()
                            if m.online{
                                SettingLine("Available while locked","Only an approval on your paired iPhone can start a remote sign-in. Stopping access clears this session until you unlock again."){
                                    Button("Stop away access"){m.stopAway()}.buttonStyle(SecondaryStyle())
                                }
                            }else{
                                SettingLine("iPhone setup","Tailscale HTTPS can list this Mac’s network name in public certificate logs. Your chosen chat receives the private approval link."){
                                    Button("Unlock and pair iPhone"){m.unlock(startingPairing:true)}
                                        .buttonStyle(SecondaryStyle()).disabled(m.unsafeBuild || !m.ready || m.active != nil || m.arming)
                                }
                            }
                        }
                    }else{
                        VStack(alignment:.leading,spacing:0){
                            Text("Getting started").font(.system(size:18,weight:.semibold)).tracking(-0.35).padding(.bottom,9)
                            step("smartphone","Pair your iPhone","Connect with Tailscale and Safari to approve sign-ins while you’re away.")
                            Rule()
                            step("shield-check","Try a practice task","Ask Codex for a fictional invoice before saving any real passwords.")
                            Rule()
                            step("key-round","Import your logins","Review Apple Passwords and Chrome exports together. Back up privately in Settings.")
                        }
                        Text("Use Touch ID or your Mac password. This private pilot needs no extra passphrase. Keep the originals.").font(.system(size:13)).foregroundStyle(Ink.muted)
                    }
                }.frame(maxWidth:830,alignment:.leading).padding(.horizontal,58).padding(.vertical,39).frame(maxWidth:.infinity)
            }
        }.ignoresSafeArea(.container,edges:.top)
    }
    func step(_ icon:String,_ title:String,_ info:String)->some View {
        HStack(alignment:.center,spacing:14){
            Glyph(icon,18).foregroundStyle(Ink.muted)
            VStack(alignment:.leading,spacing:5){
                Text(title).font(.system(size:14,weight:.semibold))
                Text(info).font(.system(size:13.5)).foregroundStyle(Ink.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }.padding(.vertical,15)
    }
}
