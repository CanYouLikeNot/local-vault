// Off-screen QA only. No app lifecycle, network, owner storage, real login or OS authentication.
import SwiftUI
import AppKit
import VaultCore

@main enum SyntheticScreens {
    @MainActor static func snapshot<V:View>(_ name:String,_ view:V,width:Int=1180,height:Int=765,dark:Bool=false) throws {
        let size=NSSize(width:width,height:height)
        let body=view.frame(width:size.width,height:size.height)
            .background(Ink.base).environment(\.colorScheme,dark ? .dark:.light)
        let hosting=NSHostingView(rootView:body)
        hosting.frame=NSRect(origin:.zero,size:size)
        let w=NSWindow(contentRect:hosting.frame,styleMask:[.borderless],backing:.buffered,defer:false)
        w.isReleasedWhenClosed=false;w.isRestorable=false
        w.appearance=NSAppearance(named:dark ? .darkAqua:.aqua)
        w.contentView=hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(until:Date().addingTimeInterval(0.16))
        hosting.layoutSubtreeIfNeeded()
        guard let rep=hosting.bitmapImageRepForCachingDisplay(in:hosting.bounds) else { throw VaultFailure.unavailable }
        hosting.cacheDisplay(in:hosting.bounds,to:rep)
        guard let data=rep.representation(using:.png,properties:[:]) else {throw VaultFailure.invalidFile}
        try data.write(to:URL(fileURLWithPath:"artifacts/"+name+".png"))
        print(name,rep.pixelsWide,rep.pixelsHigh)
        w.contentView=nil;w.close()
    }
    @MainActor static func main()throws{
        let app=NSApplication.shared;app.setActivationPolicy(.prohibited)
        let m=Model()
        try snapshot("mac-setup",RootView(m:m))
        var records=Records()
        m.exists=true;m.records=records;m.ready=true
        try snapshot("mac-welcome",RootView(m:m))
        m.tab = .transfer
        try snapshot("mac-transfer",RootView(m:m))
        m.transferState = .mounted
        try snapshot("mac-mounted",RootView(m:m))
        try snapshot("mac-transfer-dark",RootView(m:m),width:990,height:676,dark:true)
        m.transferState = .empty;m.tab = .all
        for (i,title) in ["Orchard Books","Atlas Studio","Birch & Co","Daybreak","Harbour","Orchard Books","Willow Press"].enumerated(){
            var e=Entry();e.name=title;e.verifiedSite=true
            e.alias=["Studio","Design","Personal","Personal","Work","Home","Editorial"][i]
            e.url=i==0 || i==5 ? "https://login.orchard.example/sign-in":"https://fictional.example/sign-in"
            e.username="studio@example.test"
            e.password="fictional";e.factors=[.authenticator,.email]
            e.favourite=i<2
            e.directions="Open the authenticator on my phone and select Orchard Books under Studio."
            e.notes="Monthly invoices are under Orders. The Studio account is separate from the personal one."
            e.modified=Date(timeIntervalSince1970:1797033600)
            records.entries.append(e)
        }
        let entry=records.entries[0]
        m.records=records;m.selection=entry.id;m.online=true;m.ready=true;m.exists=true
        try snapshot("mac-library",RootView(m:m))
        try snapshot("mac-dark",RootView(m:m),width:990,height:676,dark:true)
        m.tab = .settings;m.online=false
        try snapshot("mac-settings",RootView(m:m))
        var sample=Records()
        sample.enableAway=true
        sample.phone=Pairing(credential:"fixture",publicKey:"fixture",deviceKey:"fixture",site:"https://phone.example")
        for i in 0..<4 {
            var e=Entry();e.name="Orchard Books";e.password="example-only";e.username="studio@example.test"
            e.url=i==3 ? "" : "https://login.orchard.example/sign-in"
            e.source=(i==0 ? "Apple-style CSV":"Google-style CSV")+" · row 4"
            sample.entries.append(e)
        }
        m.records=sample;m.online=true
        try snapshot("mac-phone-selection",RootView(m:m),width:990,height:676)
        try sample.includeForPhoneReview(PhoneReviewPlan(sample))
        m.count=3;m.records=sample
        try snapshot("mac-phone-enabled",RootView(m:m),width:990,height:676,dark:true)
        m.tab = .all
        try snapshot("mac-phone-label",RootView(m:m),width:990,height:676)
        m.records=records;m.online=false;m.count=0
        m.tab = .requests
        m.active=TaskState(request:try LoginRequest(id:UUID().uuidString,origin:entry.origin!,alias:"Studio",task:"Find the latest studio invoice."))
        try snapshot("mac-approval",RootView(m:m))
        m.active=nil
        try snapshot("mac-editor",ModalView(m:m,item:Modal(.edit,entry:entry)),width:660,height:635)
        let csv = """
        name,url,username,password,note
        Maple Studio,https://maple.example/,demo@example.test,fictional,
        Maple Studio,https://maple.example/,demo@example.test,fictional,
        Orchard Books,https://login.orchard.example/sign-in,studio@example.test,changed,
        The Print Room,https://print.example/,demo@example.test,fictional,
        Archived,https://archive.example/,demo@example.test,,
        """
        let table=try CSVTable(Data(csv.utf8))
        let single=try ImportBatch([table])
        try snapshot("mac-import",ModalView(m:m,item:Modal(.importCSV,batch:single,preview:try ImportPlan(single,mappings:single.mappings,current:records))),width:870,height:640)
        let apple=try CSVTable(Data("Title,URL,Username,Password,Notes,OTPAuth\nMaple Studio,https://maple.example/,demo@example.test,fictional,,\nNorth Shore,https://shore.example/,demo@example.test,fictional,,fixture\nGreen Books,https://green.example/,demo@example.test,fictional,,".utf8))
        let other=try CSVTable(Data("name,url,username,password,note\nGreen Books,https://green.example/,demo@example.test,changed,\nRoot Studio,https://root.example/,demo@example.test,fictional,".utf8))
        let batch=try ImportBatch([apple,table,other],labels:["Apple.csv","Chrome - Work.csv","Chrome - Home.csv"])
        let preview=try ImportPlan(batch,mappings:batch.mappings,current:records)
        try snapshot("mac-batch",ModalView(m:m,item:Modal(.importCSV,batch:batch,preview:preview)),width:870,height:662)
        m.query="";m.tab = .all
        records.entries[0].name=String(repeating:"A long account title ",count:15)
        records.entries[0].username=String(repeating:"Wide",count:78)
        records.entries[0].directions=String(repeating:"Private instructions. ",count:19)
        m.records=records
        try snapshot("mac-narrow",RootView(m:m),width:990,height:676)
    }
}
