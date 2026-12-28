import XCTest
import CryptoKit
@testable import VaultCore

final class PhoneReviewTests:XCTestCase {
    private let host="https://login.orchard.example"
    private func account(_ prefix:String="Apple-style CSV")->Entry {
        var e=Entry()
        e.name="Private title"; e.username="private@example.test"; e.password="fictional-only"
        e.source=prefix+" · file 1 · row 2"; e.notes="private note"
        e.url=host+"/sign-in?transient=unneeded#fragment"
        return e
    }
    private func records(_ phone:P256.Signing.PrivateKey,_ entries:[Entry])->Records {
        var r=Records()
        r.phone=Pairing(credential:"fixture",publicKey:"fixture",deviceKey:phone.publicKey.x963Representation.url64,site:"https://phone.example")
        r.enableAway=true
        r.entries=entries
        return r
    }
    private func request(_ alias:String="")throws->LoginRequest {
        try LoginRequest(id:UUID().uuidString,origin:host,alias:alias,task:"Find a fictional invoice")
    }
    func testOldVaultDecodesWithoutImplicitPermission()throws {
        let r=records(P256.Signing.PrivateKey(),[account()])
        let data=try JSONEncoder().encode(r)
        XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("phoneReview"))
        let old=try JSONDecoder().decode(Records.self,from:data)
        let s=AwayShelf()
        try s.arm(old)
        XCTAssertEqual(s.count,0)
        XCTAssertThrowsError(try s.choices(request()))
        XCTAssertEqual(PhoneReviewPlan(old).count,1)
        XCTAssertEqual(old.availableForRequests.count,1) // practice only
    }
    func testOnlyOwnerMayChooseVersionAndOnlyOnce()throws {
        let phone=P256.Signing.PrivateKey()
        var r=records(phone,[account(),account(),account("Google-style CSV")])
        let plan=PhoneReviewPlan(r)
        try r.includeForPhoneReview(plan)
        XCTAssertTrue(r.allowed.isEmpty)
        XCTAssertTrue(r.entries.allSatisfy{!$0.verifiedSite})
        XCTAssertEqual(PhoneReviewPlan(r).included,3)
        XCTAssertEqual(PhoneReviewPlan(r).count,0)
        let s=AwayShelf()
        try s.arm(r)
        XCTAssertEqual(s.count,3)
        XCTAssertThrowsError(try s.choices(request("Apple login 1")))
        XCTAssertThrowsError(try s.choices(LoginRequest(id:UUID().uuidString,origin:"https://other.orchard.example",alias:"",task:"Review")))
        let req=try request(), choices=try s.choices(req)
        XCTAssertEqual(choices.map(\.account),["Apple login 1","Apple login 2","Google login 1"])
        for item in choices {
            XCTAssertEqual(item.confirmWebsite,true)
            let body=String(decoding:item.signed,as:UTF8.self)
            for field in ["private@example.test","Private title","fictional-only","private note","transient","fragment","file 1","row 2"] {
                XCTAssertFalse(body.contains(field))
            }
        }
        let signature=try phone.signature(for:choices[1].signed).rawRepresentation.url64
        XCTAssertThrowsError(try s.consume(id:req.id,signature:signature,choice:0))
        XCTAssertThrowsError(try s.consume(id:req.id,signature:signature,choice:1))
        let fresh=try s.choices(request())
        let proof=try phone.signature(for:fresh[1].signed).rawRepresentation.url64
        let chosen=try s.consume(id:fresh[1].request.id,signature:proof,choice:1)
        XCTAssertEqual(chosen.0,r.entries[1].id)
        XCTAssertEqual(chosen.1.url,host+"/sign-in")
        XCTAssertTrue(r.entries[1].url.hasSuffix("#fragment"))
        XCTAssertThrowsError(try s.consume(id:fresh[1].request.id,signature:proof,choice:1))
        let expired=try s.choices(request(),monotonic:0)
        XCTAssertThrowsError(try s.consume(id:expired[0].request.id,signature:phone.signature(for:expired[0].signed).rawRepresentation.url64,monotonic:120))
    }
    func testUnusableExcludedAndArchivedItemsRemainPrivate()throws {
        let phone=P256.Signing.PrivateKey()
        var list=["","http://unsafe.example/","android://example","https://localhost","https://intranet.local",
                  "https://user@wrong.example",Practice.origin,"https://other.example:9876"].map{v -> Entry in
            var e=account();e.url=v;return e
        }
        let missing=list.count
        var archived=account(),excluded=account(),empty=account(),noUser=account()
        archived.archived=true;excluded.excluded=true;empty.password="";noUser.username=""
        list += [archived,excluded,empty,noUser]
        var r=records(phone,list)
        let plan=PhoneReviewPlan(r)
        XCTAssertEqual(plan.count,1);XCTAssertEqual(plan.needsWebsite,missing)
        try r.includeForPhoneReview(plan)
        XCTAssertEqual(r.entries.compactMap(\.phoneLabel),["Apple login 1"])
        XCTAssertNil(r.entries.first?.phoneLabel)
        let s=AwayShelf();try s.arm(r)
        XCTAssertEqual(s.count,1)
        let details=try s.begin(request())
        r.clearPhoneReviews();try s.arm(r)
        XCTAssertEqual(s.count,0)
        XCTAssertThrowsError(try s.consume(id:details.request.id,signature:phone.signature(for:details.signed).rawRepresentation.url64))
    }
    func testNoFutureAccessOrTransferOnRestore()throws {
        let phone=P256.Signing.PrivateKey()
        var r=records(phone,[account()])
        let plan=PhoneReviewPlan(r)
        var changed=r; changed.log("Changed")
        XCTAssertThrowsError(try changed.includeForPhoneReview(plan))
        changed=r;changed.enableAway=false
        XCTAssertThrowsError(try changed.includeForPhoneReview(plan))
        changed=r; changed.phone=nil
        XCTAssertThrowsError(try changed.includeForPhoneReview(plan))
        changed=r;changed.phone?.deviceKey="other"
        XCTAssertThrowsError(try changed.includeForPhoneReview(plan))
        try r.includeForPhoneReview(plan)
        try r.upsert(account())
        XCTAssertNil(r.entries.last?.phoneLabel)
        XCTAssertEqual(PhoneReviewPlan(r).count,1)
        let roundTrip=try JSONDecoder().decode(Records.self,from:JSONEncoder().encode(r))
        XCTAssertEqual(roundTrip,r)
        XCTAssertEqual(PhoneReviewPlan(roundTrip).included,1)
        let backup=try VaultCipher.backup(r)
        let restored=try VaultCipher.recover(backup.file,key:backup.key)
        XCTAssertNil(restored.phone)
        XCTAssertTrue(restored.entries.allSatisfy{$0.phoneReview==nil && !$0.verifiedSite})
        XCTAssertTrue(try VaultCipher.checkBackup(backup.file,key:backup.key,against:r).matches)
    }
    func testMetadataChangeKeepsApprovalButCredentialEditsOrExclusionRevokeIt()throws {
        var r=records(P256.Signing.PrivateKey(),[account()])
        try r.includeForPhoneReview(PhoneReviewPlan(r))
        var favourite=r.entries[0];favourite.favourite=true;try r.upsert(favourite)
        XCTAssertEqual(r.entries[0].phoneLabel,"Apple login 1")
        let changes:[(inout Entry)->Void]=[
            {$0.url="https://another.example/"},{$0.username="other"},{$0.password="changed"},{$0.archived=true},
            {$0.excluded=true},{$0.factors=[.sms]},{$0.clearPhoneReview()}
        ]
        for change in changes {
            var copy=r,e=r.entries[0];change(&e);try copy.upsert(e)
            XCTAssertNil(copy.entries[0].phoneLabel)
        }
    }
    func testExistingChoicesAndMaximumAccountCount()throws {
        var verified=account()
        verified.verifiedSite=true;verified.alias="APPLE LOGIN 1"
        var r=records(P256.Signing.PrivateKey(),[verified]+(0..<100).map{_ in account()})
        let plan=PhoneReviewPlan(r)
        XCTAssertEqual(plan.count,99);XCTAssertEqual(plan.heldBack,1)
        try r.includeForPhoneReview(plan)
        XCTAssertEqual(r.entries[1].phoneLabel,"Apple login 2")
        let s=AwayShelf();try s.arm(r)
        XCTAssertEqual(try s.choices(request()).count,100)
        var other=account();other.verifiedSite=true;other.alias="Apple login 2"
        XCTAssertThrowsError(try r.upsert(other))
        r.clearPhoneReviews()
        XCTAssertEqual(r.allowed.count,1)
    }
    func testKeepVersionsRespectsExplicitChoicesAndNeverOverwrites()throws {
        let table=try CSVTable(Data("""
        name,url,username,password,note
        First,https://login.orchard.example/,private@example.test,example-a,
        Second,https://login.orchard.example/,private@example.test,example-b,
        Second,https://login.orchard.example/,private@example.test,example-b,
        Third,https://other.example/,,example-c,
        Fourth,https://other.example/,,example-d,
        Missing,https://missing.example/,name,,
        """.utf8))
        let r=records(P256.Signing.PrivateKey(),[account()])
        var p=try ImportPlan(table,mapping:table.suggested,current:r)
        p.rows[1].choice = .skip
        XCTAssertEqual(p.undecidedVersions,3)
        p.keepUndecidedVersions()
        XCTAssertEqual(p.rows.map(\.choice),[.separate,.skip,.skip,.add,.add,.skip])
        XCTAssertEqual(p.undecidedVersions,0)
        let after=try p.applying(to:r,verifyWebsites:true)
        XCTAssertEqual(after.entries.first,r.entries.first)
        XCTAssertEqual(after.entries.count,4)
        XCTAssertTrue(after.allowed.isEmpty)
        XCTAssertEqual(PhoneReviewPlan(after).included,0)
    }
}
