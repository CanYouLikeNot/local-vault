import XCTest
@testable import VaultCore

final class ImportTests:XCTestCase {
    func table(_ text:String)throws->CSVTable {try CSVTable(Data(text.utf8))}
    func testAppleGoogleAndReimport() throws {
        let apple=try table("\u{FEFF}Title,URL,Username,Password,Notes,OTPAuth\r\nFixture,https://books.example/,one,\"  A,B\"\"X  \",\"two\r\nlines\",\r\n")
        let google=try table("name,url,username,password,note\nFixture,https://books.example/,one,\"  A,B\"\"X  \",\"two\r\nlines\"\nOther,https://books.example/,two,fixture-only,more")
        let r=Records()
        let p=try ImportPlan(apple,mapping:apple.suggested,current:r)
        let v=try p.applying(to:r)
        XCTAssertEqual(v.entries.count,1)
        XCTAssertTrue(v.entries[0].password=="  A,B\"X  ");XCTAssertEqual(v.entries[0].notes,"two\r\nlines")
        XCTAssertFalse(v.entries[0].verifiedSite)
        let q=try ImportPlan(google,mapping:google.suggested,current:v)
        XCTAssertEqual(q.count(.duplicate),1);XCTAssertEqual(q.count(.new),1)
        let out=try q.applying(to:v,verifyWebsites:true)
        XCTAssertEqual(out.entries.count,2);XCTAssertTrue(out.entries[1].verifiedSite)
        XCTAssertThrowsError(try q.applying(to:out))
        let again=try ImportPlan(google,mapping:google.suggested,current:out)
        XCTAssertEqual(again.count(.duplicate),2);XCTAssertEqual(again.accepted,0)
        let repeatApple=try ImportPlan(apple,mapping:apple.suggested,current:out)
        XCTAssertEqual(repeatApple.count(.duplicate),1);XCTAssertEqual(repeatApple.accepted,0)
        XCTAssertEqual(out.entries[0].notes,"two\r\nlines")
        XCTAssertEqual(out.entries[1].notes,"more")
    }
    func testConflictAndUnsupported() throws {
        let table=try table("title;url;username;password;notes;OTPAuth\nX;https://x.example;alex;old;old;\nX;https://x.example;alex;new;new;\nZ;https://z.example;bob;value;;fixture\nBroken;row")
        let r=Records()
        var p=try ImportPlan(table,mapping:table.suggested,current:r)
        XCTAssertEqual(p.count(.new),0);XCTAssertEqual(p.count(.conflict),2)
        XCTAssertEqual(p.count(.invalid),2);XCTAssertThrowsError(try p.applying(to:r))
        p.rows[0].choice = .add
        XCTAssertTrue(try p.applying(to:r).entries.first?.password=="old")
        let second=try self.table("name,url,username,password,note\nX,https://x.example,alex,new,incoming")
        let one=try p.applying(to:r)
        var q=try ImportPlan(second,mapping:second.suggested,current:one)
        XCTAssertEqual(q.rows[0].choice,.deferRow)
        q.rows[0].choice = .replace
        XCTAssertTrue(try q.applying(to:one).entries.first?.password=="new")
        XCTAssertTrue(one.entries.first?.password=="old")
    }
    func testMappingAndPreservation() throws {
        let f=try table("a,b,c,d,e\nF,https://a.example,User,=1+1,\"Ends with  \"")
        var m=f.suggested;XCTAssertFalse(m.valid(f))
        m.name=0;m.url=1;m.username=2;m.password=3;m.notes=4
        let v=Records()
        let out=try ImportPlan(f,mapping:m,current:v).applying(to:v)
        XCTAssertTrue(out.entries[0].password=="=1+1")
        XCTAssertEqual(out.entries[0].notes,"Ends with  ")
        let again=try ImportPlan(f,mapping:m,current:out)
        XCTAssertEqual(again.accepted,0);XCTAssertEqual(again.count(.duplicate),1)
        XCTAssertEqual(out.entries.count,1)
        let changed=try table("a,b,c,d,e\nF,https://a.example,User,=1+1,Second note")
        var merge=try ImportPlan(changed,mapping:m,current:out)
        XCTAssertTrue(merge.rows[0].mergePossible);merge.rows[0].choice = .merge
        let merged=try merge.applying(to:out)
        XCTAssertEqual(merged.entries.first?.notes,"Ends with  \nSecond note")
        XCTAssertEqual(merged.entries.count,1)
        XCTAssertEqual(try ImportPlan(changed,mapping:m,current:merged).accepted,0)
        XCTAssertThrowsError(try table("A,B\n\"invalid\nnext"))
        XCTAssertThrowsError(try table("A,B\n\"one\"two,three"))
        XCTAssertThrowsError(try CSVTable(Data([0xFF,0x00])))
    }
    func testExactUnicodeAndDistinctCases() throws {
        let f=try table("name,url,username,password\nT,https://t.example,Me,\u{E9}\nT,https://t.example,Me,e\u{0301}\nT,https://t.example,me,n")
        let p=try ImportPlan(f,mapping:f.suggested,current:Records())
        XCTAssertEqual(p.count(.new),1); XCTAssertEqual(p.count(.conflict),2)
    }
}

