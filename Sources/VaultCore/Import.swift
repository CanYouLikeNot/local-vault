import Foundation

public struct CSVTable {
    public let header:[String]
    public let rows:[[String]]
    public let byteCount:Int
    public static func normal(_ name:String) -> String {
        name.trimmingCharacters(in:.whitespacesAndNewlines).lowercased().filter { $0.isLetter || $0.isNumber }
    }
    public init(_ input:Data) throws {
        byteCount=input.count
        guard !input.isEmpty, input.count<=16*1024*1024 else { throw VaultFailure.tooLarge }
        guard var content=String(data:input,encoding:.utf8), !content.contains("\0") else { throw VaultFailure.invalidCSV }
        if content.first=="\u{feff}" { content.removeFirst() }
        let first=content.prefix(while:{ !$0.isNewline })
        let delimiter:Character=[Character(","),";","\t"].max { a,b in
            first.filter({ $0==a }).count < first.filter({ $0==b }).count
        } ?? ","
        var field="", row=[String](), all=[[String]]()
        var inQuotes=false,afterQuote=false
        func appendField() throws {
            guard row.count<128,field.utf8.count<=131_072 else { throw VaultFailure.tooLarge }
            row.append(field);field="";afterQuote=false
        }
        func finishRow() throws {
            guard all.count<50_001 else { throw VaultFailure.tooLarge }
            try appendField()
            if row.count>1 || row.first != "" { all.append(row) }
            row=[]
        }
        for x in content {
            if inQuotes {
                if x=="\"" { inQuotes=false;afterQuote=true } else { field.append(x) }
            } else if x==delimiter { try appendField() }
            else if x=="\n" || x=="\r" || x=="\r\n" { try finishRow() }
            else if x=="\"" {
                if afterQuote { field.append("\"");afterQuote=false;inQuotes=true }
                else if field.isEmpty { inQuotes=true }
                else { throw VaultFailure.invalidCSV }
            } else if afterQuote { throw VaultFailure.invalidCSV }
            else { field.append(x) }
        }
        guard !inQuotes else { throw VaultFailure.invalidCSV }
        if !field.isEmpty || !row.isEmpty || afterQuote { try finishRow() }
        guard !all.isEmpty, all[0].count>1, all[0].allSatisfy({ $0.utf8.count<=96 && !$0.contains(where:\.isNewline) }),
              all.count>1 || ColumnMap(all[0]).password>=0 else { throw VaultFailure.invalidCSV }
        header=all.removeFirst()
        rows=all
    }
    public var suggested:ColumnMap { ColumnMap(header) }
    public var automatic:Bool {
        let names=header.map(Self.normal)
        guard detectedSource != "Mapped CSV",Set(names).count==names.count,suggested.valid(self) else{return false}
        let known=Set(["name","title","url","username","password","notes","note","otpauth"])
        return names.allSatisfy(known.contains) && !(names.contains("name") && names.contains("title"))
            && !(names.contains("note") && names.contains("notes"))
    }
    public var detectedSource:String {
        let names=Set(header.map(Self.normal))
        if names.contains("title") && names.contains("url") && names.contains("username") && names.contains("password") {return "Apple-style CSV"}
        if names.contains("name") && names.contains("url") && names.contains("username") && names.contains("password") {return "Google-style CSV"}
        return "Mapped CSV"
    }
}

public struct ColumnMap:Equatable {
    public var name:Int, username:Int,password:Int,url:Int,notes:Int,privateMFA:Int
    public private(set) var sensitive:Set<Int>
    public init(_ header:[String]){
        let n=header.map(CSVTable.normal)
        func find(_ keys:[String])->Int { n.firstIndex(where:{keys.contains($0)}) ?? -1 }
        name=find(["name","title","label","sitename","itemname"])
        username=find(["loginusername","username","login","email","user","account"])
        password=find(["password","loginpassword","pass","pwd"])
        url=find(["origin","website","url","loginurl","loginuri","site","uri","weblogin"])
        notes=find(["notes","note","comments","extra","description"])
        privateMFA=find(["mfainstructions","mfanote","mfahint","twofactorinstructions"])
        sensitive=Set(n.indices.filter { i in ["otpauth","otp","seed","secret","recovery","passkey","backupcode","authenticator","privatekey","2fakey","mfakey"].contains(where:{n[i].contains($0)}) })
    }
    public var chosen:[Int] { [name,username,password,url,notes,privateMFA].filter { $0>=0 } }
    public func valid(_ table:CSVTable)->Bool {
        password>=0 && (url>=0 || name>=0) && sensitive==table.suggested.sensitive &&
            chosen.allSatisfy({table.header.indices.contains($0)}) && Set(chosen).count==chosen.count &&
            sensitive.isDisjoint(with:Set(chosen))
    }
}

public enum ImportDecision: String,CaseIterable {
    case add="Add",skip="Skip",deferRow="Decide later",replace="Use incoming",separate="Keep both",merge="Keep both notes"
}
public enum ImportKind:String,CaseIterable {
    case new="New", duplicate="Duplicate", conflict="Conflict", invalid="Unsupported"
}
public struct ImportRow:Identifiable {
    public let id:Int
    public let file:Int
    public let number:Int
    public let omittedAuthenticator:Bool
    public let kind:ImportKind
    public let reason:String
    public let candidate:Entry?
    public let target:UUID?
    public var choice:ImportDecision
    public let mergePossible:Bool
    public var options:[ImportDecision] {
        switch kind {
        case .new: return [.add,.skip]
        case .duplicate,.invalid: return [.skip]
        case .conflict:
            var ops:[ImportDecision]=[.deferRow,.skip,target==nil ? .add:.separate]
            if target != nil {ops.append(.replace)}
            if mergePossible && target != nil {ops.append(.merge)}
            return ops
        }
    }
}

public struct ImportPlan:Identifiable {
    public let id=UUID()
    public let base:UUID
    public let source:String
    public var rows:[ImportRow]
    public let ignoredByFile:[[Int]]
    public var ignored:[Int] {ignoredByFile.first ?? []}
    public static func matches(_ lhs:String,_ rhs:String) -> Bool { lhs.utf8.elementsEqual(rhs.utf8) }
    public func count(_ kind:ImportKind) -> Int {rows.filter{$0.kind==kind}.count}
    public var accepted:Int {rows.filter{ ![ImportDecision.skip,.deferRow].contains($0.choice) }.count}
    public var undecidedVersions:Int {
        rows.lazy.filter { $0.kind == .conflict && $0.choice == .deferRow }.count
    }
    /// Preview only. Keep explicit decisions and never offer an implicit replacement.
    public mutating func keepUndecidedVersions() {
        for i in rows.indices where rows[i].kind == .conflict && rows[i].choice == .deferRow {
            let decision:ImportDecision = rows[i].target == nil ? .add : .separate
            if rows[i].options.contains(decision) { rows[i].choice=decision }
        }
    }
    public func applying(to original:Records,verifyWebsites:Bool=false) throws -> Records {
        guard original.revision==base else { throw VaultFailure.stale }
        guard accepted>0 else { throw VaultFailure.empty }
        var out=original, touched=Set<UUID>()
        var aliases=[String:Int]()
        let positions=Dictionary(uniqueKeysWithValues:original.entries.enumerated().map{($0.element.id,$0.offset)})
        func alias(_ e:Entry)->String {(e.origin ?? "")+"\0"+e.displayAlias.lowercased()}
        for e in out.entries where e.eligible {aliases[alias(e),default:0]+=1}
        for e in out.entries {
            if let label=e.phoneLabel,let host=e.origin {aliases[host+"\0"+label.lowercased(),default:0]+=1}
        }
        for row in rows where row.choice == .add || row.choice == .separate {
            if let e=row.candidate {aliases[alias(e),default:0]+=1}
        }
        for row in rows {
            guard row.options.contains(row.choice) else {throw VaultFailure.stale}
            guard var incoming=row.candidate else {continue}
            switch row.choice {
            case .skip,.deferRow:continue
            case .add,.separate:
                // Never implicitly trust a conflict or an ambiguous login URL.
                if row.kind == .new,row.choice == .add,verifyWebsites,!row.omittedAuthenticator,
                   let origin=incoming.origin,origin != Practice.origin,Entry.safeLabel(incoming.displayAlias),
                   !incoming.url.contains("?"),!incoming.url.contains("#"),
                   aliases[alias(incoming)]==1 {incoming.verifiedSite=true}
                out.entries.append(incoming)
            case .replace,.merge:
                guard let id=row.target,let pos=positions[id] else {throw VaultFailure.stale}
                guard touched.insert(id).inserted else {throw VaultFailure.multipleUpdates}
                var old=out.entries[pos]
                if row.choice == .merge {
                    guard row.mergePossible else {throw VaultFailure.stale}
                    if !incoming.notes.isEmpty && !Self.matches(old.notes,incoming.notes) { old.notes += (old.notes.isEmpty ? "" : "\n")+incoming.notes }
                    if !incoming.directions.isEmpty && !Self.matches(old.directions,incoming.directions) {old.directions += (old.directions.isEmpty ? "" : "\n")+incoming.directions}
                } else {
                    old.password=incoming.password;old.url=incoming.url;old.username=incoming.username;old.name=incoming.name
                    if !incoming.notes.isEmpty {old.notes=incoming.notes}
                    old.source=incoming.source;old.verifiedSite=false
                    if !incoming.directions.isEmpty { old.directions=incoming.directions }
                }
                old.revision=UUID();old.modified=Date();old.clearPhoneReview()
                out.entries[pos]=try old.validated()
            }
        }
        out.log("Imported \(accepted) records from \(source). Left \(rows.count-accepted) unchanged.")
        try out.validate()
        return out
    }
}

