import Foundation

public struct ExportFailure:Error {
    public let index:Int
    public let message:String
    init(file:Int,cause:Error){
        index=file
        let reason:String
        switch cause{
        case VaultFailure.tooLarge,VaultFailure.batchSize:
            reason=VaultFailure.batchSize.errorDescription!
        case VaultFailure.invalidCSV:
            reason="Use UTF-8 CSV with a header row and consistent quoting."
        default:
            reason="Choose a local, readable export you own. Links and folders aren’t supported."
        }
        message="File \(file+1) couldn’t be read. "+reason+" Nothing was imported."
    }
}

/// Lives only in the preview. File names never go into Entries, History or MCP.
public struct ImportBatch {
    public let tables: [CSVTable]
    public let labels: [String]
    public let size: Int
    public let total: Int
    public let hasAuthenticator: Bool
    public let automatic: Bool
    public let mappings: [ColumnMap]
    public var source: String { tables.count == 1 ? tables[0].detectedSource : "\(tables.count) CSV files" }

    public init(_ tables:[CSVTable], labels:[String]?=nil) throws {
        guard (1...16).contains(tables.count), labels == nil || labels?.count == tables.count,
              tables.reduce(0,{$0+$1.byteCount})<=32*1024*1024, tables.reduce(0,{$0+$1.rows.count})<=50_000
        else {throw VaultFailure.batchSize}
        self.tables=tables
        self.labels=labels ?? tables.map(\.detectedSource)
        size=tables.reduce(0){$0+$1.byteCount}
        total=tables.reduce(0){$0+$1.rows.count}
        automatic=tables.allSatisfy(\.automatic)
        mappings=tables.map(\.suggested)
        hasAuthenticator=tables.contains{table in
            let fields=table.suggested.sensitive.filter {Self.authenticator(table.header[$0])}
            return !fields.isEmpty && table.rows.contains{line in
                fields.contains{line.indices.contains($0) && !line[$0].isEmpty}
            }
        }
    }

    public init(urls:[URL]) throws {
        guard (1...16).contains(urls.count) else {throw VaultFailure.batchSize}
        var tables=[CSVTable](),total=0,bytes=0
        for (index,url) in urls.enumerated() {
            do{
                guard url.isFileURL else {throw VaultFailure.invalidCSV}
                let data=try PrivateFiles.read(url,max:min(16*1024*1024,32*1024*1024-bytes),ownerOnly:true)
                let table=try CSVTable(data)
                bytes+=data.count;total+=table.rows.count
                guard total<=50_000 else {throw VaultFailure.batchSize}
                tables.append(table)
            }catch {throw ExportFailure(file:index,cause:error)}
        }
        try self.init(tables,labels:urls.map{String($0.lastPathComponent.filter{!$0.isNewline}.prefix(96))})
    }
    static func authenticator(_ header:String)->Bool{
        ["otpauth","otpauthurl","totp","logintotp","totpsecret","authenticatorkey"].contains(CSVTable.normal(header))
    }
    public func label(_ i:Int)->String { "File \(i+1)  ·  "+labels[i]+"  ·  \(tables[i].rows.count) rows" }
}

/// Identity and content comparison are deliberately byte-exact for usernames,
/// passwords and notes. No digests or plaintext indices are written out.
private struct Identity: Hashable {
    let site: Data, user: Data
    init(_ e:Entry) {site=Data((e.origin ?? e.url).utf8);user=Data(e.username.utf8)}
}
private struct Fields: Hashable {
    let name:Data, url:Data, password:Data, notes:Data, directions:Data
    init(_ e:Entry) {
        name=Data(e.name.utf8);url=Data(e.url.utf8);password=Data(e.password.utf8)
        notes=Data(e.notes.utf8);directions=Data(e.directions.utf8)
    }
}
private struct Matches {
    var existing=[Entry]()
    var saved=Set<Fields>()
    var incoming=Set<Fields>()
}
private struct Line {
    var file:Int,number:Int
    var omitted=false
    var entry:Entry?
    var issue:String?
}

extension ImportPlan {
    public init(_ table:CSVTable,mapping:ColumnMap,current:Records) throws {
        try self.init(ImportBatch([table]),mappings:[mapping],current:current)
    }
    public init(_ batch:ImportBatch,mappings:[ColumnMap],current:Records,omitAuthenticator:Bool=false) throws {
        guard mappings.count==batch.tables.count else {throw VaultFailure.noHeader}
        base=current.revision;source=batch.source
        var ignored=[[Int]](),groups=[Identity:Matches](),lines=[Line]()
        lines.reserveCapacity(batch.total)
        // Archived entries also count as matches, but cannot be overwritten.
        for e in current.entries {
            let key=Identity(e)
            groups[key,default:Matches()].existing.append(e)
            groups[key]!.saved.insert(Fields(e))
        }
        for (f,t) in batch.tables.enumerated() {
            let m=mappings[f]
            guard m.valid(t) else {throw VaultFailure.noHeader}
            ignored.append(t.header.indices.filter{!m.chosen.contains($0)})
            let style=t.detectedSource
            let allowed=m.sensitive.filter{ImportBatch.authenticator(t.header[$0])}
            for (i,line) in t.rows.enumerated() {
                let number=i+2
                var l=Line(file:f,number:number)
                guard line.count==t.header.count else {
                    l.issue="Column count differs";lines.append(l);continue
                }
                let sensitive=m.sensitive.filter{!line[$0].isEmpty}
                if !sensitive.isEmpty {
                    guard omitAuthenticator,sensitive.isSubset(of:allowed) else{
                        l.issue=sensitive.isSubset(of:allowed) ? "Has an authenticator key" : "Separate secret or recovery field"
                        lines.append(l);continue
                    }
                    l.omitted=true
                }
                func read(_ i:Int)->String {i>=0 ? line[i] : ""}
                var e=Entry()
                e.name=read(m.name);e.url=read(m.url);e.username=read(m.username);e.password=read(m.password)
                e.notes=read(m.notes);e.directions=read(m.privateMFA)
                e.source=style+(batch.tables.count>1 ? " · file \(f+1)":"")+" · row \(number)"
                if e.name.isEmpty {e.name=e.origin.map{String($0.dropFirst(8))} ?? ""}
                guard !e.name.isEmpty,!e.password.isEmpty,
                      ![e.notes,e.directions,e.username,e.name,e.url,e.password].contains(where:{$0.localizedCaseInsensitiveContains("otpauth://")}),
                      let clean=try? e.validated() else {
                    l.issue="Missing or unsupported field";lines.append(l);continue
                }
                l.entry=clean
                let key=Identity(clean),fields=Fields(clean)
                if groups[key]?.saved.contains(fields)==true {
                    l.issue="Already saved"
                } else if !groups[key,default:Matches()].incoming.insert(fields).inserted {
                    l.issue="Repeated in this import"
                }
                lines.append(l)
            }
        }
        ignoredByFile=ignored
        var preview=[ImportRow]()
        preview.reserveCapacity(lines.count)
        for (i,line) in lines.enumerated(){
            func append(_ kind:ImportKind,_ reason:String,_ choice:ImportDecision,_ target:UUID?=nil,_ merge:Bool=false) {
                let label=line.omitted ? reason+" · key omitted":reason
                preview.append(ImportRow(id:i+2,file:line.file,number:line.number,omittedAuthenticator:line.omitted,
                    kind:kind,reason:label,candidate:line.entry,target:target,choice:choice,mergePossible:merge))
            }
            if let issue=line.issue {append(line.entry==nil ? .invalid:.duplicate,issue,.skip);continue}
            guard let e=line.entry,let group=groups[Identity(e)] else {throw VaultFailure.invalidCSV}
            let saved=group.existing
            let one=saved.count==1 && !saved[0].archived ? saved[0]:nil
            let merge=one.map{Self.matches(e.password,$0.password) && Self.matches(e.url,$0.url) && Self.matches(e.name,$0.name)} ?? false
            if group.incoming.count>1 || !saved.isEmpty || e.username.isEmpty || e.origin==nil {
                let why:String
                if e.origin==nil {why="Check website"}
                else if e.username.isEmpty {why="No username"}
                else if group.incoming.count>1 {why="Versions disagree"}
                else if saved.contains(where:\.archived) {why="Also in Archive"}
                else if merge {why="Notes differ"}
                else {why="Check account or password"}
                append(.conflict,why,.deferRow,one?.id,merge)
            }else{append(.new,"New login",.add)}
        }
        rows=preview
    }
}

public struct ImportReport:Equatable {
    public let files:Int,added:Int,updated:Int,duplicates:Int,unsupported:Int,deferred:Int,excludedKeys:Int,enabled:Int
    public init(plan:ImportPlan,result:Records) {
        files=plan.ignoredByFile.count
        added=plan.rows.filter{[.add,.separate].contains($0.choice)}.count
        updated=plan.rows.filter{[.replace,.merge].contains($0.choice)}.count
        duplicates=plan.count(.duplicate);unsupported=plan.count(.invalid)
        deferred=plan.rows.count-plan.accepted-duplicates-unsupported
        excludedKeys=plan.rows.filter{$0.omittedAuthenticator && ![.skip,.deferRow].contains($0.choice)}.count
        let ids=Set(plan.rows.compactMap{$0.candidate?.id})
        enabled=result.allowed.filter{ids.contains($0.id)}.count
    }
    public var summary:String {
        "\(added) added  ·  \(updated) updated  ·  \(duplicates) duplicates  ·  \(deferred) left out  ·  \(unsupported) unsupported"
    }
}
