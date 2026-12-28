import XCTest
@testable import VaultCore

final class BatchTests:XCTestCase {
    private func table(_ body:String) throws ->CSVTable {try CSVTable(Data(body.utf8))}
    private func google(_ rows:String) throws ->CSVTable {
        try table("name,url,username,password,note\n"+rows)
    }
    private func plan(_ tables:[CSVTable],records:Records=Records(),omit:Bool=false) throws ->ImportPlan {
        let batch=try ImportBatch(tables)
        return try ImportPlan(batch,mappings:batch.mappings,current:records,omitAuthenticator:omit)
    }
    func testFourPrivateExportsOrderAndRepeat() throws {
        let r=Records()
        let a=try table("\u{feff}Title,URL,Username,Password,Notes,OTPAuth\r\nBooks,https://books.example/,a,alpha,\"A, B\",\r\nTools,https://tools.example/,b,one,,\r\n")
        let b=try google("Books,https://books.example/,a,alpha,\"A, B\"\nTools,https://tools.example/,b,two,")
        let c=try google("Mail,https://mail.example/,c,new,\nTools,https://tools.example/,b,two,")
        let d=try google("Bank,https://bank.example/,d,fictional,\nBad,https://other.example/,e,,")
        for exports in [[a,b,c,d],[d,c,b,a],[c,b,d,a],[b,d,a,c]] {
            let batch=try ImportBatch(exports,labels:["privateA","privateB","privateC","privateD"])
            XCTAssertTrue(batch.automatic)
            let p=try ImportPlan(batch,mappings:batch.mappings,current:r)
            XCTAssertEqual(Set(p.rows.map(\.id)).count,8)
            XCTAssertEqual(p.count(.new),3);XCTAssertEqual(p.count(.duplicate),2)
            XCTAssertEqual(p.count(.conflict),2);XCTAssertEqual(p.count(.invalid),1)
            XCTAssertEqual(p.accepted,3)
            let out=try p.applying(to:r)
            XCTAssertTrue(out.allowed.isEmpty)
            XCTAssertEqual(Set(out.entries.map(\.name)),Set(["Books","Mail","Bank"]))
            XCTAssertFalse(String(decoding:try JSONEncoder().encode(out),as:UTF8.self).contains("privateA"))
            let report=ImportReport(plan:p,result:out)
            XCTAssertEqual(report.added,3);XCTAssertEqual(report.deferred,2);XCTAssertEqual(report.unsupported,1)
            let next=try plan(exports,records:out)
            XCTAssertEqual(next.accepted,0);XCTAssertEqual(next.count(.duplicate),5)
            XCTAssertThrowsError(try p.applying(to:out))
        }
    }
    func testNoProfileGetsImplicitAccessOrWrongSite() throws {
        let r=Records()
        let g=try google("Site,https://a.example/,one,first,\nSite,https://a.example/,two,second,\nOther,https://b.example/?id=x,three,third,")
        let p=try plan([g],records:r)
        XCTAssertEqual(p.count(.new),3)
        let out=try p.applying(to:r,verifyWebsites:true)
        XCTAssertTrue(out.allowed.isEmpty)
        let c=try google("A,https://c.example/,one,1,\nA,https://c.example/,one,2,")
        var q=try plan([c],records:r)
        XCTAssertEqual(q.accepted,0)
        q.rows[1].choice = .add
        XCTAssertTrue(try q.applying(to:r,verifyWebsites:true).allowed.isEmpty)
    }
    func testOmitSeparateAuthenticatorNeverImportsIt() throws {
        let r=Records()
        let a=try table("Title,URL,Username,Password,Notes,OTPAuth\nS,https://s.example/,one,keep,test,otpauth://totp/fictional\nF,https://f.example/,two,keep,otpauth://totp/fictional,\n")
        let b=try table("name,url,username,password,recovery_codes\nS,https://r.example/,two,keep,fictional")
        XCTAssertTrue(try ImportBatch([a]).hasAuthenticator)
        XCTAssertEqual(try plan([a,b]).accepted,0)
        let p=try plan([a,b],records:r,omit:true)
        XCTAssertEqual(p.accepted,1);XCTAssertEqual(p.count(.invalid),2)
        let out=try p.applying(to:r,verifyWebsites:true)
        XCTAssertTrue(out.allowed.isEmpty)
        XCTAssertTrue(out.entries[0].factors.isEmpty)
        XCTAssertTrue(out.entries[0].otpSecret.isEmpty)
        XCTAssertEqual(out.entries[0].password,"keep")
        XCTAssertFalse(String(decoding:try JSONEncoder().encode(out),as:UTF8.self).contains("fictional"))
        XCTAssertEqual(ImportReport(plan:p,result:out).excludedKeys,1)
        var map=a.suggested;map.password=5;XCTAssertFalse(map.valid(a))
    }
    func testReplacementKeepsSecurityAndAvoidsDoubleUpdates() throws {
        var r=Records(),e=Entry()
        e.name="A";e.username="one";e.password="initial";e.url="https://a.example/"
        e.verifiedSite=true;e.excluded=true;e.factors=[.sms];e.directions="Private";e.notes="Keep"
        try r.upsert(e)
        let g=try google("A,https://a.example/,one,new,\nA,https://a.example/,one,other,")
        var p=try plan([g],records:r)
        XCTAssertEqual(p.accepted,0)
        p.rows[0].choice = .replace;p.rows[1].choice = .replace
        XCTAssertThrowsError(try p.applying(to:r))
        XCTAssertEqual(r.entries.first?.password,"initial")
        p.rows[1].choice = .skip
        let saved=try p.applying(to:r,verifyWebsites:true).entries[0]
        XCTAssertFalse(saved.verifiedSite);XCTAssertTrue(saved.excluded)
        XCTAssertEqual(saved.factors,[.sms]);XCTAssertEqual(saved.directions,"Private")
        XCTAssertEqual(saved.notes,"Keep");XCTAssertEqual(saved.password,"new")
        r.entries[0].archived=true
        let q=try plan([g],records:r)
        XCTAssertTrue(q.rows.allSatisfy{!$0.options.contains(.replace)})
    }
    func testLimitsAndPrivatePickerRead() throws {
        let a=try google("A,https://a.example/,one,value,")
        XCTAssertThrowsError(try ImportBatch([]))
        XCTAssertThrowsError(try ImportBatch(Array(repeating:a,count:17)))
        XCTAssertThrowsError(try ImportBatch([a],labels:[]))
        XCTAssertThrowsError(try ImportPlan(ImportBatch([a]),mappings:[],current:Records()))
        let ambiguous=try table("url,name,username,password,password\nhttps://a.example,A,one,first,second")
        XCTAssertFalse(ambiguous.automatic)
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try PrivateFiles.prepare(dir)
        defer { try? FileManager.default.removeItem(at:dir) }
        let file=dir.appendingPathComponent("fixture.csv"),link=dir.appendingPathComponent("link.csv")
        try PrivateFiles.write(Data("name,username,password,url\nA,one,b,https://a.example/".utf8),to:file)
        try FileManager.default.createSymbolicLink(at:link,withDestinationURL:file)
        XCTAssertEqual(try ImportBatch(urls:[file]).total,1)
        XCTAssertThrowsError(try ImportBatch(urls:[file,link])){error in
            let e=error as? ExportFailure
            XCTAssertEqual(e?.index,1);XCTAssertFalse(e?.message.contains("link.csv") ?? true)
        }
        XCTAssertThrowsError(try ImportBatch(urls:[dir]))
        let hard=dir.appendingPathComponent("hard.csv")
        try FileManager.default.linkItem(at:file,to:hard)
        XCTAssertThrowsError(try ImportBatch(urls:[hard]))
    }
    func testEmptyProfileAndRepeatedManyRowsDoNotAbortReview() throws {
        let empty=try table("name,url,username,password,note\r\n")
        let big=try google(String(repeating:"Example,https://demo.example/,one,sample,\n",count:5000))
        let mixed=try plan([empty,big])
        XCTAssertEqual(mixed.count(.new),1)
        XCTAssertEqual(mixed.count(.duplicate),4999)
        XCTAssertEqual(mixed.rows[0].file,1)
        XCTAssertThrowsError(try ImportBatch(Array(repeating:big,count:11)))
    }
}
