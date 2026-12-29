import SwiftUI
import AppKit
import VaultCore
import UniformTypeIdentifiers

enum Tab:String,Identifiable,CaseIterable {
    case all="All logins",stars="Favourites",websites="Needs a website",archive="Archive",requests="Agent access",activity="Activity",settings="Settings",transfer="Import"
    var id:String {rawValue}
    var icon:String {switch self{
    case .all:return "key";case .stars:return "star";case .websites:return "globe";case .archive:return "archivebox"
    case .requests:return "iphone.and.arrow.forward";case .activity:return "clock";case .settings:return "gearshape";case .transfer:return "upload"}}
}

struct Modal:Identifiable {
    enum Kind {case edit,importCSV,backup,recover,checkBackup,undo}
    let id=UUID()
    var kind:Kind
    var entry:Entry?
    var batch:ImportBatch?
    var preview:ImportPlan?
    var backup:Data?
    var key:String?
    init(_ kind:Kind,entry:Entry?=nil,batch:ImportBatch?=nil,preview:ImportPlan?=nil,backup:Data?=nil,key:String?=nil){
        self.kind=kind;self.entry=entry;self.batch=batch;self.preview=preview;self.backup=backup;self.key=key
    }
}

struct TaskState: Identifiable {
    var id:String {request.id}
    var request:LoginRequest
    var phase="pending",kind="",away=false
    var entryID:UUID?
    var began=Date()
    var usedPhone=false
}

@MainActor final class Model:ObservableObject {
    @Published var records:Records?
    @Published var exists=false
    @Published var tab:Tab = .all
    @Published var query=""
    @Published var selection:UUID?
    @Published var sheet:Modal?
    @Published var warning:String?
    @Published var notice:String?
    @Published var unsafeBuild=false
    @Published var installed=false
    @Published var ready=false
    private var airDropService:NSSharingService?
    @Published var pairingURL:String? {
        didSet { if pairingURL != oldValue { airDropService=nil } }
    }
    @Published var candidate:(phone:Pairing,code:String)?
    @Published var online=false
    @Published var arming=false
    @Published var count=0
    @Published var active:TaskState?
    @Published var reveals:UUID?
    @Published var chosen:UUID?
    @Published var lastAccess="No active session"
    @Published var canUndo=false
    @Published var epoch=UUID()
    @Published var secretCode=""
    @Published private(set) var checking:String?
    @Published var lastImport:ImportReport?
    @Published private(set) var reviewID:UUID?
    @Published var transferState:VaultTransfer.State = .empty
    @Published private(set) var transferBusy=false
    private let transfer=VaultTransfer()
    private let owner=OwnerCheck()
    private let store=Store()
    private var gateway:Worker?,browser:Worker?
    private let shelf=AwayShelf()
    private var pendingEvents=[History]()
    private var credentialSeed:String?
    private var factors:[Factor]=[]
    private var lastAction=ProcessInfo.processInfo.systemUptime
    private var timer:Timer?
    private var pairDeadline=Date.distantPast
    private var observerTokens=[NSObjectProtocol]()
    private var localMonitor:Any?
    private var tokenGeneration=UUID()
    private var started=false
    private var pasteboardChange:Int?
    private var previousImportRevision:UUID?
    private var armSite:String?
    var isOpen:Bool {records != nil}
    var idleForUpdate:Bool {
        installed && !unsafeBuild && !isOpen && !owner.running && checking == nil &&
        active == nil && browser == nil && !online && !arming && !shelf.armed &&
        pairingURL == nil && candidate == nil && sheet == nil && reviewID == nil &&
        !transferBusy && transferState == .empty && pasteboardChange == nil
    }
    var now:TimeInterval {ProcessInfo.processInfo.systemUptime}
    var all:[Entry] {records?.entries ?? []}
    var shown:[Entry] {
        let q=query.trimmingCharacters(in:.whitespacesAndNewlines)
        return all.filter { e in
            (tab == .archive ? e.archived : !e.archived) && (tab != .stars || e.favourite) &&
            (tab != .websites || e.phoneSignInURL == nil) &&
            (q.isEmpty || [e.name,e.alias,e.username,e.url,e.tags,e.phoneLabel ?? ""].contains(where:{$0.localizedCaseInsensitiveContains(q)}))
        }.sorted{$0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending}
    }
    var current:Entry? {shown.first(where:{$0.id==selection}) ?? shown.first}
    var matches:[Entry] {
        guard let a=active else{return []}
        return (records?.availableForRequests ?? []).filter { $0.origin==a.request.origin && (a.request.alias.isEmpty || $0.displayAlias.caseInsensitiveCompare(a.request.alias) == .orderedSame) }
    }
    var selectedLogin:Entry? {matches.first(where:{$0.id==chosen}) ?? (matches.count==1 ? matches[0] : nil)}
    func show(_ error:Error){
        if let failure=error as? ExportFailure {warning=failure.message;return}
        warning=(error as? VaultFailure)?.errorDescription ?? "The operation could not be completed. The vault has not been replaced."
    }
    func touch(){lastAction=now}
    func begin(){
        guard !started else{return};started=true
        signal(SIGPIPE,SIG_IGN)
        do {
            try Runtime.validate()
            try PrivateFiles.prepare(store.folder)
            guard AppMutex.acquire() else{warning="Another copy of Local Vault is running.";unsafeBuild=true;return}
            installed=true;exists=store.exists
            connect()
            checkTransfer()
        }catch{unsafeBuild=true;show(error)}
        let ws=NSWorkspace.shared.notificationCenter
        observerTokens.append(ws.addObserver(forName:NSWorkspace.didUnmountNotification,object:nil,queue:.main){[weak self] _ in
            Task{@MainActor in if self?.transferState == .mounted {self?.checkTransfer()}}
        })
        for key in [NSWorkspace.willSleepNotification,NSWorkspace.sessionDidResignActiveNotification] {
            observerTokens.append(ws.addObserver(forName:key,object:nil,queue:.main){[weak self] _ in
                Task{@MainActor in self?.lock(sleep:true)}
            })
        }
        for key in ["com.apple.screenIsLocked","com.apple.screensaver.didstart"]{
            observerTokens.append(DistributedNotificationCenter.default().addObserver(forName:NSNotification.Name(key),object:nil,queue:.main){[weak self] _ in
                Task{@MainActor in self?.lock()}
            })
        }
        observerTokens.append(NotificationCenter.default.addObserver(forName:NSApplication.willTerminateNotification,object:nil,queue:.main){[weak self] _ in
            MainActor.assumeIsolated {self?.terminate()}
        })
        localMonitor=NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.leftMouseDown,.scrollWheel,.rightMouseDown]){ [weak self] event in
            MainActor.assumeIsolated {self?.touch()};return event
        }
        timer=Timer.scheduledTimer(withTimeInterval:1,repeats:true){ [weak self] _ in Task{@MainActor in self?.tick()} }
    }
    func tick(){
        if isOpen && now-lastAction>Double((records?.lockMinutes ?? 5)*60){lock()}
        if (pairingURL != nil || candidate != nil) && Date()>pairDeadline {cancelPairing()}
        if let a=active,Date().timeIntervalSince(a.began)>(a.phase=="pending" ? 120:900) {end("expired")}
    }
    func connect(){
        guard installed,gateway==nil else{return}
        do{
            gateway=try Worker(script:"service.mjs",handler:{[weak self] m in self?.event(m)},onExit:{[weak self] in
                guard let self else{return};self.gateway?.stop();self.gateway=nil;self.ready=false
                self.cleanup();self.shelf.disarm();self.online=false;self.arming=false;self.armSite=nil;self.count=0
                self.warning="The sign-in service stopped. No further requests are available. Reconnect in Settings."
            })
        }catch{show(error)}
    }
    @discardableResult func send(_ m:Message)->Bool {gateway?.send(m) ?? false}
    func terminate(){owner.cancel();end();stopAway();gateway?.stop();gateway=nil;store.lock();records=nil;clearCopy()}
    func cancelCheck(){owner.cancel()}
    func unlock(_ initial:Records?=nil, startingPairing:Bool=false){
        if startingPairing {
            guard exists,initial == nil,ready,!online,active == nil,sheet == nil,!arming else{return}
        }
        guard !isOpen,installed,!owner.running,initial == nil || !exists else{return}
        let creating = !exists, folder=store.folder, generation=epoch, modal=sheet?.id
        warning=nil;checking=startingPairing ? "Unlock and start iPhone pairing" : (creating ? "Create your local vault":"Unlock Local Vault")
        owner.start { context in
            let isolated=Store(folder:folder)
            return try creating ? isolated.prepareCreation(initial ?? Records(),context:context) : isolated.prepareUnlock(context:context,startingPairing:startingPairing)
        } completion:{[weak self] result in
            guard let self else{return}
            self.checking=nil
            guard self.epoch==generation,!self.isOpen,self.sheet?.id==modal else{return}
            self.completeOpening(result,restored:initial != nil,startingPairing:startingPairing)
        }
    }
    private func completeOpening(_ result:Result<Store.Opening,Error>,restored:Bool,startingPairing:Bool){
        do{
            var data=try store.accept(result.get())
            exists=true
            if !pendingEvents.isEmpty {
                data.history=Array((pendingEvents.reversed()+data.history).prefix(250));data.revision=UUID()
                try store.save(data);pendingEvents=[]
            }
            records=data;touch();warning=nil;notice=nil;epoch=UUID()
            if restored {sheet=nil;notice="Backup restored. Confirm the websites and pair your phone again."}
            if startingPairing && active == nil {
                tab = .settings
                // The dedicated Mac prompt just authenticated both intentions.
                // A paired phone cannot be overwritten. Confirmation still needs
                // the phone passkey, comparison and a separate owner check.
                if data.phone == nil && ready && !online && !arming && !restored {
                    startPairing()
                    return
                }
            }
            if active != nil {tab = .requests}
            if data.enableAway && data.phone != nil && active==nil && ready {arm()}
        }catch{
            store.lock();exists=store.exists
            if error is VaultFailure {show(error)}else{warning="Unable to open the vault. Authentication was cancelled or the file could not be verified."}
        }
    }
    func lock(sleep:Bool=false) {
        owner.cancel();cancelReading();lastImport=nil
        if active != nil && (sleep || active?.away != true){end()}
        if pairingURL != nil || candidate != nil {cancelPairing()}
        if sleep {stopAway()}
        clearCopy();reveals=nil;selection=nil;sheet=nil;query="";records=nil;store.lock();epoch=UUID()
        if active?.away != true {chosen=nil;secretCode=""}
        if active==nil {tab = .all}
        warning=nil;notice=nil
        for window in NSApp.windows {if window.isSheet {window.sheetParent?.endSheet(window)}}
    }
    func fresh(_ reason:String,failed:(()->Void)?=nil,then:@escaping ()->Void){
        guard let revision=records?.revision,!owner.running else{return}
        let generation=epoch,modal=sheet?.id
        do{
            let verify=try store.verifier(reason)
            warning=nil;checking=reason
            owner.start(work:verify){[weak self] result in
                guard let self else{return}
                self.checking=nil
                guard self.records?.revision==revision,self.epoch==generation,self.sheet?.id==modal else{
                    self.show(VaultFailure.stale);failed?();return
                }
                switch result {
                case .success:self.touch();then()
                case .failure(let error):self.show(error as? VaultFailure ?? .cancelled);failed?()
                }
            }
        }catch{show(error);failed?()}
    }
    @discardableResult func save(_ r:Records,snapshot:Bool=false,rearm:Bool=true)->Bool {
        do {
            try store.save(r,snapshot:snapshot)
            records=r
            if snapshot {previousImportRevision=r.revision;canUndo=true}
            else if previousImportRevision != r.revision {canUndo=false}
            if rearm && active != nil {end()}
            if rearm&&online {
                if r.enableAway&&r.phone != nil {try shelf.arm(r);count=shelf.count}
                else{stopAway()}
            }
            return true
        }catch{if rearm&&online{stopAway()};show(error);return false}
    }
    func audit(_ event:String,_ id:UUID?=nil){
        guard var r=records else {
            pendingEvents.append(History(event,id))
            if pendingEvents.count>250 {pendingEvents.removeFirst()}
            return
        }
        r.log(event,id)
        if !save(r,rearm:false){warning="Activity could not be saved. The session has stopped.";cleanup();stopAway()}
    }
    func saveLogin(_ login:Entry){
        if let old=records?.entries.first(where:{$0.id==login.id}),old.excluded && !login.excluded{
            fresh("Allow agent requests for this account"){self.commitLogin(login)}
        }else{commitLogin(login)}
    }
    private func commitLogin(_ login:Entry){
        guard var data=records else{return}
        do{
            try data.upsert(login)
            if save(data){sheet=nil;tab=login.archived ? .archive : .all;query="";selection=login.id;notice="Login saved locally."}
        }catch{show(error)}
    }
    func changeSettings(exclusions:Bool?=nil,minutes:Int?=nil){
        if exclusions==false {
            fresh("Turn off account exclusions"){self.commitSettings(exclusions:false,minutes:minutes)}
        }else{commitSettings(exclusions:exclusions,minutes:minutes)}
    }
    func includePhoneLogins(_ plan:PhoneReviewPlan) {
        guard isOpen, online, active==nil, plan.count>0 else {show(VaultFailure.unavailable);return}
        let quantity=plan.count==1 ? "1 login" : "\(plan.count) logins"
        fresh("Allow one-task iPhone requests for \(quantity)") {
            guard self.online,self.active==nil,var r=self.records else {self.show(VaultFailure.unavailable);return}
            do {
                try r.includeForPhoneReview(plan)
                if self.save(r) {
                    self.notice="\(quantity) added to iPhone approvals. Each sign-in needs your permission."
                }
            } catch { self.show(error) }
        }
    }
    func removePhoneLogins() {
        guard var r=records else {return}
        r.clearPhoneReviews()
        r.log("Removed the iPhone-only login selection")
        if save(r) {notice="Removed iPhone-only requests. Individually confirmed sites are unchanged."}
    }
    private func commitSettings(exclusions:Bool?,minutes:Int?){
        guard var r=records else{return}
        if let exclusions {
            r.useExclusions=exclusions
        }
        if let minutes {r.lockMinutes=minutes}
        r.log("Updated vault settings");save(r)
    }
    func reveal(_ entry:Entry){
        if reveals==entry.id {reveals=nil;return}
        fresh("Reveal the selected password"){[weak self] in
            self?.reveals=entry.id
            DispatchQueue.main.asyncAfter(deadline:.now()+12){[weak self] in self?.reveals=nil}
        }
    }
    func copyPassword(_ entry:Entry) {
        fresh("Copy the selected password for 20 seconds"){self.copyAfterCheck(entry)}
    }
    private func copyAfterCheck(_ entry:Entry){
        guard let expected=PasswordPasteboard.write(entry.password,to:.general) else {
            warning="Could not copy the password. Try again on this Mac."
            return
        }
        pasteboardChange=expected
        notice="Copied on this Mac for 20 seconds. Clipboard managers may retain copies."
        DispatchQueue.main.asyncAfter(deadline:.now()+20){[weak self] in if self?.pasteboardChange==expected {self?.clearCopy()}}
    }
    func clearCopy(){
        if let expected=pasteboardChange { PasswordPasteboard.clear(.general,ifUnchanged:expected) }
        pasteboardChange=nil
    }
    func cancelReading(){reviewID=nil}
    func checkTransfer(){useTransfer(.inspect)}
    func prepareTransfer(){guard isOpen,transferState == .empty else{return};useTransfer(.create)}
    func ejectConfirmed(){guard isOpen,transferState == .mounted || transferState == .detached else{return};useTransfer(.eject)}
    func showTransfer(){guard isOpen,transferState == .mounted else{return};useTransfer(.show)}
    func selectExports(){
        if transferState == .mounted {useTransfer(.pick)}else{pickCSV()}
    }
    func copyFolder(){guard isOpen,transferState == .mounted else{return};useTransfer(.copy)}
    private enum TransferIntent{case inspect,create,pick,show,copy,eject}
    private func useTransfer(_ intent:TransferIntent){
        guard installed,!transferBusy else{return}
        let t=transfer,generation=epoch
        transferBusy=true
        if intent != .inspect {warning=nil;notice=nil}
        DispatchQueue.global(qos:.userInitiated).async {[weak self] in
            let result=Result{()throws->VaultTransfer.State in
                if intent == .create {try t.create()}
                if intent == .eject {try t.ejectConfirmed()}
                return try t.inspect()
            }
            let state=(try? result.get()) ?? (try? t.inspect()) ?? .uncertain
            DispatchQueue.main.async { [weak self] in
                guard let self else{return}
                self.transferBusy=false;self.transferState=state
                guard generation==self.epoch,self.isOpen else{return}
                if case .failure(let error)=result{
                    if case VaultTransfer.Failure.busy=error {
                        self.warning="The transfer folder is in use. Close files or previews in it and try ejecting again."
                    }else if intent == .create && state == .empty{
                        self.warning="An encrypted transfer folder couldn’t be created on this Mac. You can choose files from another private location."
                    }else{self.warning="Local Vault couldn’t verify the transfer folder. Check it in Finder before continuing."}
                    return
                }
                switch intent {
                case .inspect:break
                case .create:self.notice="Temporary folder ready. Use Copy path, then press ⇧⌘G in a save window and paste."
                case .eject:self.notice="Temporary transfer closed. The original password managers are unchanged."
                case .show,.pick,.copy:
                    guard state == .mounted else{self.warning="The temporary folder is no longer mounted.";return}
                    if intent == .pick {self.pickCSV(in:t.mount)}
                    if intent == .show && !NSWorkspace.shared.open(t.mount) {self.show(VaultFailure.unavailable)}
                    if intent == .copy {
                        let p=NSPasteboard.general;p.clearContents();p.setString(t.mount.path,forType:.string)
                        self.notice="Folder path copied. Press ⇧⌘G in a save window, paste the path and press Return."
                    }
                }
            }
        }
    }
    func pickCSV(in directory:URL?=nil){
        guard isOpen,!owner.running,sheet==nil,reviewID==nil else{return}
        let p=NSOpenPanel();p.canChooseDirectories=false;p.allowsMultipleSelection=true
        p.resolvesAliases=false;p.allowedContentTypes=[.commaSeparatedText,.plainText,.tabSeparatedText]
        p.message="Select your exports together. You can check every change before saving."
        p.prompt="Review";if let directory {p.directoryURL=directory}
        let generation=epoch
        guard p.runModal() == .OK,isOpen,epoch==generation,!p.urls.isEmpty else{return}
        readExports(p.urls)
    }
    private func readExports(_ urls:[URL]){
        guard let current=records,reviewID==nil else{return}
        let token=UUID();reviewID=token;warning=nil;notice=nil
        DispatchQueue.global(qos:.userInitiated).async {[weak self] in
            let result=Result { ()throws->Modal in
                let b=try ImportBatch(urls:urls)
                let p=b.automatic ? try ImportPlan(b,mappings:b.mappings,current:current):nil
                return Modal(.importCSV,batch:b,preview:p)
            }
            DispatchQueue.main.async {[weak self] in
                guard let self,self.reviewID==token else{return}
                self.reviewID=nil
                guard self.sheet==nil,self.records?.revision==current.revision else{self.show(VaultFailure.stale);return}
                do{self.sheet=try result.get()}catch{self.show(error)}
            }
        }
    }
    func applyImport(_ plan:ImportPlan,verify:Bool){
        if verify {
            fresh("Confirm the selected websites for agent requests"){self.commitImport(plan,verify:true)}
        }else{commitImport(plan,verify:false)}
    }
    private func commitImport(_ plan:ImportPlan,verify:Bool){
        guard let r=records else{return}
        do {
            let data=try plan.applying(to:r,verifyWebsites:verify)
            if save(data,snapshot:true) {
                lastImport=ImportReport(plan:plan,result:data)
                sheet=nil;tab = .all;query="";notice=lastImport?.summary
            }
        }catch{show(error)}
    }
    func undoImport(){
        fresh("Undo the last import"){self.commitUndo()}
    }
    private func commitUndo(){
        guard canUndo,let r=records,r.revision==previousImportRevision else{return}
        do{var previous=try store.previousImport();previous.log("Undid the last import")
            if save(previous){sheet=nil;lastImport=nil;canUndo=false;notice="Import reversed. The original managers are unchanged."}
        }catch{show(error)}
    }
    func makeBackup(){
        fresh("Create an encrypted backup with a separate recovery key"){self.prepareBackup()}
    }
    private func prepareBackup(){
        guard let data=records else{return}
        do{
            let b=try VaultCipher.backup(data)
            sheet=Modal(.backup,backup:b.file,key:b.key)
        }catch{show(error)}
    }
    func finishBackup(_ file:Data){
        let p=NSSavePanel();p.nameFieldStringValue="Local Vault "+Date().formatted(.iso8601.year().month().day())+".lvbackup"
        guard p.runModal() == .OK,let url=p.url,isOpen else{return}
        do{try PrivateFiles.write(file,to:url,createOnly:true)
            guard try PrivateFiles.read(url)==file else{throw VaultFailure.invalidFile}
            sheet=nil;notice="Encrypted backup saved and read back. Keep the matching key separately."
        }catch{show(error)}
    }
    func restoreFile(checkOnly:Bool=false) {
        guard checkOnly ? isOpen : !exists else{return}
        let generation=epoch
        let p=NSOpenPanel();p.canChooseDirectories=false;p.allowsMultipleSelection=false
        p.prompt=checkOnly ? "Check":"Open"
        guard p.runModal() == .OK,let url=p.url,generation==epoch else{return}
        do{sheet=Modal(checkOnly ? .checkBackup:.recover,backup:try PrivateFiles.read(url))}catch{show(error)}
    }
}


extension Model {
    func pair(){
        guard isOpen,ready,active==nil else{return}
        fresh("Pair an iPhone for remote sign-in approvals"){self.startPairing()}
    }
    private func startPairing(){
        guard ready,active==nil,let local=records,local.phone==nil,!online else{show(VaultFailure.unavailable);return}
        stopAway();pairDeadline=Date().addingTimeInterval(180);arming=true
        if !send(["type":"pair"]){arming=false;show(VaultFailure.unavailable)}
    }
    func offerPairingByAirDrop() {
        guard isOpen, ready, arming, active == nil, candidate == nil, !owner.running,
              let raw=pairingURL, let link=PairInvitation.link(raw,expires:pairDeadline) else {
            warning="Start a fresh pairing before sending the link."
            return
        }
        let items:[Any]=[link as NSURL]
        guard let service=NSSharingService(named:.sendViaAirDrop), service.canPerform(withItems:items) else {
            warning="AirDrop is unavailable. Use the private QR code instead."
            return
        }
        warning=nil
        airDropService=service
        service.perform(withItems:items)
    }
    func cancelPairing(){
        pairingURL=nil;candidate=nil;arming=false
        send(["type":"disarm"]);shelf.disarm();armSite=nil;online=false;count=0
    }
    func confirmPair(){
        guard let p=candidate,Date()<pairDeadline else{return}
        fresh("Confirm this iPhone and enable Away mode"){self.commitPairing(p.phone)}
    }
    private func commitPairing(_ phone:Pairing){
        guard var r=records,let p=candidate,p.phone==phone,Date()<pairDeadline,active==nil,ready else{
            show(VaultFailure.unavailable);return
        }
        do {
            r.clearPhoneReviews()
            r.phone=p.phone;r.enableAway=true;r.log("Paired iPhone and enabled Away mode")
            guard save(r,rearm:false) else{return}
            try shelf.arm(r);count=shelf.count
            pairingURL=nil;candidate=nil;arming=true;armSite=p.phone.site
            guard send(["type":"paired","phone":try p.phone.message()]) else{throw VaultFailure.unavailable}
        }catch{stopAway();show(error)}
    }
    func arm(){
        guard let r=records,let phone=r.phone,r.enableAway,active==nil,ready else{return}
        do{
            try shelf.arm(r);count=shelf.count
            if online&&armSite==phone.site{return}
            arming=true;armSite=phone.site
            guard send(["type":"arm","phone":try phone.message()]) else{throw VaultFailure.unavailable}
        }catch{stopAway();show(error)}
    }
    func enableRemote(){
        fresh("Allow iPhone-approved logins while this editor is locked"){self.resumeRemote()}
    }
    private func resumeRemote(){
        guard var r=records,r.phone != nil,active==nil else{return}
        r.enableAway=true;r.log("Enabled Away mode")
        if save(r,rearm:false){arm()}
    }
    func stopAway(){
        if active?.away == true {end()}
        shelf.disarm();online=false;count=0;arming=false;armSite=nil
        pairingURL=nil;candidate=nil
        send(["type":"disarm"])
    }
    func disableRemote(forget:Bool=false){
        if forget {fresh("Remove the paired iPhone"){self.removeRemote(forget:true)}}
        else{removeRemote(forget:false)}
    }
    private func removeRemote(forget:Bool){
        stopAway()
        if var r=records {
            r.enableAway=false
            if forget {r.phone=nil;r.clearPhoneReviews()}
            r.log(forget ? "Removed paired iPhone" : "Disabled Away mode")
            save(r,rearm:false)
        }
    }
    func event(_ m:Message) {
        guard let type=m["type"] as? String else{return}
        switch type {
        case "listening": ready=true;if records?.enableAway==true {arm()}
        case "online":
            guard shelf.armed else{stopAway();return}
            online=true;arming=false;notice="Away mode is ready. Relock the editor whenever you like."
        case "portalLost":
            cleanup();shelf.disarm();online=false;arming=false;count=0;pairingURL=nil;candidate=nil;armSite=nil
            warning="The private iPhone link is unavailable. Check Tailscale and private HTTPS port 9843, then try again."
        case "pairURL":
            guard arming,isOpen,let url=m["url"] as? String, PairInvitation.link(url,expires:pairDeadline) != nil else{cancelPairing();return}
            pairingURL=url;pairDeadline=Date().addingTimeInterval(180)
        case "pairedCandidate":
            guard isOpen,pairingURL != nil,Date()<pairDeadline,let code=m["code"] as? String,
                  let cred=m["credential"] as? String,let key=m["publicKey"] as? String,
                  let dev=m["deviceKey"] as? String,let site=m["site"] as? String,
                  pairingURL?.hasPrefix(site+"/#pair.")==true else{cancelPairing();return}
            pairingURL=nil;candidate=(Pairing(credential:cred,publicKey:key,deviceKey:dev,site:site),code)
        case "request":
            guard let id=m["id"] as? String,let origin=m["origin"] as? String,let alias=m["alias"] as? String,let reason=m["task"] as? String else{return}
            do {
                guard active==nil,pairingURL==nil,candidate==nil,!arming else{throw VaultFailure.unavailable}
                let req=try LoginRequest(id:id,origin:origin,alias:alias,task:reason)
                active=TaskState(request:req);chosen=nil
                if online&&shelf.armed {
                    let check=try shelf.choices(req)
                    active?.away=true
                    guard send(["type":"challenge","id":id,"choices":check.map(\.encoded)]) else {throw VaultFailure.unavailable}
                }else{
                    send(["type":"local","id":id]);tab = .requests
                    NSApp.activate(ignoringOtherApps:true)
                    NSApp.windows.first(where:{$0.canBecomeMain})?.makeKeyAndOrderFront(nil)
                }
            }catch{
                if active?.id==id {cleanup()}
                send(["type":"ended","id":id,"state":"denied"])
            }
        case "phoneApproved":
            guard let r=active,r.away,r.phase=="pending",r.id==m["id"] as? String,let sig=m["signature"] as? String else{return}
            do{let (id,login)=try shelf.consume(id:r.id,signature:sig,choice:m["choice"] as? Int ?? 0);try launch(login,id:id,remote:true)}
            catch{end("failed")}
        case "cancel":
            guard active?.id==m["id"] as? String else{return}
            let a=active
            cleanup();lastAccess="Access ended"
            if exists {audit(a?.phase=="pending" ? "Request closed before approval":"Session ended",a?.entryID)}
        case "ownerCode":
            guard active?.away==true,active?.id==m["id"] as? String,let code=m["code"] as? String else{return}
            supply(code)
        case "ownerConfirm":
            if active?.away==true&&active?.id==m["id"] as? String {checkLogin()}
        case "action":
            guard let r=active,r.phase=="ready",r.id==m["id"] as? String else{return}
            if browser?.send(m) != true {end("failed")}
        default:break
        }
    }
    func allowLocal(){
        guard let a=active,a.phase=="pending",!a.away,let e=selectedLogin,
              e.eligible,e.origin==a.request.origin else{return}
        fresh("Approve one sign-in to "+a.request.origin,failed:{
            if self.active?.id==a.id {self.end("denied")}
        }){
            guard self.active?.id==a.id else{return}
            guard Date().timeIntervalSince(a.began)<120,self.selectedLogin?.id==e.id else{self.end("expired");return}
            do{try self.launch(AuthorisedLogin(e),id:e.id,remote:false)}catch{self.end("failed")}
        }
    }
    private func launch(_ login:AuthorisedLogin,id:UUID,remote:Bool)throws{
        guard let a=active,a.phase=="pending",browser==nil,Origin.of(login.url)==a.request.origin,
              (remote ? shelf.armed : isOpen),Date().timeIntervalSince(a.began)<120 else{throw VaultFailure.unavailable}
        try Runtime.validate()
        let token=UUID();tokenGeneration=token
        active?.phase="signing_in";active?.entryID=id;active?.began=Date()
        if login.factors.contains(.localCode){credentialSeed=login.otpSecret}
        factors=login.factors
        audit(remote ? "Approved on paired phone" : "Approved on Mac",id)
        guard active?.id==a.id else {throw VaultFailure.unavailable}
        let worker=try Worker(script:"worker.mjs",handler:{[weak self] m in
            guard let self,self.tokenGeneration==token else{return};self.browserEvent(m)
        },onExit:{[weak self] in if self?.tokenGeneration==token {self?.end("failed")}})
        browser=worker
        guard send(["type":"running","id":a.id]),worker.send(["type":"login","origin":a.request.origin,"away":remote,
            "login":["url":login.url,"username":login.username,"password":login.password]]) else{throw VaultFailure.unavailable}
    }
    private func browserEvent(_ m:Message){
        guard let a=active,let type=m["type"] as? String else{return}
        if type=="actionResult",let key=m["key"] as? String,let result=m["result"] as? Message,a.phase=="ready"{
            send(["type":"actionResult","id":a.id,"key":key,"result":result]);return
        }
        guard type=="progress",let state=m["state"] as? String,["ready","needs_owner","signing_in"].contains(state) else{end("failed");return}
        let kind=m["kind"] as? String ?? ""
        active?.phase=state;active?.kind=kind
        let hint=m["codeHint"] as? String
        if state=="needs_owner",kind=="code",credentialSeed != nil,
           (hint=="totp" || (hint=="unknown" && factors==[.localCode])) {
            let wait=30-Int(Date().timeIntervalSince1970)%30
            let token=tokenGeneration
            DispatchQueue.main.asyncAfter(deadline:.now()+Double(wait<=4 ? wait+1:0)){[weak self] in
                guard let self,self.tokenGeneration==token,let s=self.credentialSeed else{return}
                self.credentialSeed=nil
                if let value=try? TOTP.code(secret:s){self.supply(value)}else{self.end("failed")}
            }
            return
        }
        if state=="ready"{credentialSeed=nil;secretCode="";audit("Chrome session ready",a.entryID)}
        send(["type":"progress","id":a.id,"state":state,"kind":kind])
    }
    func supply(_ value:String){
        guard let a=active,a.phase=="needs_owner",a.kind=="code",(4...10).contains(value.count),value.allSatisfy({$0.isASCII && $0.isNumber}) else{return}
        secretCode="";active?.phase="signing_in";credentialSeed=nil
        send(["type":"progress","id":a.id,"state":"signing_in"])
        if browser?.send(["type":"code","code":value]) != true {end("failed")}
    }
    func checkLogin(){
        guard active?.phase=="needs_owner" else{return}
        secretCode="";active?.phase="signing_in";browser?.send(["type":"confirm"])
    }
    func phoneHandover(){
        guard let a=active,!a.away,a.phase=="needs_owner",!a.usedPhone else{return}
        fresh("Open iPhone Mirroring once for this sign-in"){self.openPhone(a.id)}
    }
    private func openPhone(_ id:String){
        guard let a=active,a.id==id,!a.away,a.phase=="needs_owner",!a.usedPhone else{return}
        active?.usedPhone=true
        let url=URL(fileURLWithPath:"/System/Applications/iPhone Mirroring.app")
        NSWorkspace.shared.openApplication(at:url,configuration:.init()){[weak self] app,error in
            if app==nil||error != nil {Task{@MainActor in self?.warning="Mirroring is unavailable. Complete this step on your iPhone."}}
        }
    }
    func end(_ status:String="closed"){
        guard let a=active else{return}
        cleanup();lastAccess=status=="failed" ? "Sign-in did not complete. Check the selected site." : "Access ended"
        send(["type":"ended","id":a.id,"state":status])
        audit(status=="denied" ? "Declined sign-in" : status=="failed" ? "Sign-in stopped" : "Session ended",a.entryID)
    }
    private func cleanup(){
        tokenGeneration=UUID();browser?.stop();browser=nil;shelf.cancel();active=nil
        credentialSeed=nil;secretCode="";factors=[];chosen=nil
    }
}

