import XCTest
import CryptoKit
@testable import VaultCore

final class CoreTests:XCTestCase {
    func example() -> Entry {
        var e=Entry()
        e.name="Orchard"; e.url="https://login.orchard.example/sign-in";e.alias="Studio"
        e.password="fixture-only \u{2013} \u{00e9}\n";e.username="studio@example.test"
        e.notes="Private note fixture";e.directions="My own app";e.verifiedSite=true
        return e
    }
    func testOrigin() throws {
        XCTAssertEqual(Origin.of("https://LOGIN.Orchard.example:443/a"),"https://login.orchard.example")
        for value in ["http://orchard.example","https://localhost","https://127.0.0.1","https://[::1]",
            "https://orchard.example:80/","https://login.orchard.example@other.example",
            "https://orchard.example%2f.other.example","https://orchard.example./","https://xn--abc.example",
            "https://orchard.example\\@other.example", "https://or chard.example", "https://a.internal/"] {
            XCTAssertNil(Origin.of(value))
        }
    }
    func testRecords() throws {
        var r=Records(); var e=example()
        try r.upsert(e); e.id=UUID()
        XCTAssertThrowsError(try r.upsert(e))
        e.alias="Home"; e.excluded=true
        try r.upsert(e); XCTAssertEqual(r.allowed.count,2)
        r.useExclusions=true; XCTAssertEqual(r.allowed.count,1)
        try r.upsert(e); XCTAssertThrowsError(try r.upsert(e))
    }
    func testEncryptedBackup() throws {
        var r=Records();try r.upsert(example())
        r.enableAway=true
        let b=try VaultCipher.backup(r)
        for marker in [example().password,example().username,example().name,example().notes,b.key] {
            XCTAssertNil(b.file.range(of:Data(marker.utf8)))
        }
        let restored=try VaultCipher.recover(b.file,key:b.key)
        XCTAssertEqual(Array(restored.entries[0].password.utf8),Array(example().password.utf8))
        XCTAssertFalse(restored.entries[0].verifiedSite); XCTAssertFalse(restored.enableAway)
        XCTAssertThrowsError(try VaultCipher.recover(b.file,key:VaultCipher.backup(r).key))
        var bad=b.file;bad[bad.count-1] ^= 1
        XCTAssertThrowsError(try VaultCipher.recover(bad,key:b.key))
    }
    func testReadOnlyBackupCheckAndByteExactDifferences() throws {
        var r=Records(),e=example();e.password="\u{E9}"
        try r.upsert(e)
        let saved=r,b=try VaultCipher.backup(r)
        let check=try VaultCipher.checkBackup(b.file,key:b.key,against:r)
        XCTAssertEqual(check.count,1);XCTAssertTrue(check.matches)
        XCTAssertEqual(r,saved)
        r.log("New activity");r.enableAway=true;r.entries[0].verifiedSite=false
        XCTAssertTrue(try VaultCipher.checkBackup(b.file,key:b.key,against:r).matches)
        r.entries[0].password="e\u{0301}"
        XCTAssertFalse(try VaultCipher.checkBackup(b.file,key:b.key,against:r).matches)
        XCTAssertThrowsError(try VaultCipher.checkBackup(b.file,key:"no key",against: r))
        var bad=b.file;bad[bad.count-1]^=1
        XCTAssertThrowsError(try VaultCipher.checkBackup(bad,key:b.key,against:r))
    }
    func testTransferRejectsUnknownFoldersAndSymlinks() throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try PrivateFiles.prepare(folder)
        defer{try? FileManager.default.removeItem(at:folder)}
        let path=folder.appendingPathComponent("Transfer.noindex")
        let other=folder.appendingPathComponent("Fixture")
        try PrivateFiles.prepare(other)
        let sentinel=other.appendingPathComponent("unchanged")
        try PrivateFiles.write(Data("fixture".utf8),to:sentinel)
        let space=VaultTransfer(base:folder)
        try FileManager.default.createSymbolicLink(at:path,withDestinationURL:other)
        XCTAssertThrowsError(try space.create())
        XCTAssertThrowsError(try space.ejectConfirmed())
        XCTAssertEqual(try PrivateFiles.read(sentinel),Data("fixture".utf8))
        try FileManager.default.removeItem(at:path)
        try PrivateFiles.prepare(path)
        XCTAssertThrowsError(try space.create())
        XCTAssertThrowsError(try space.ejectConfirmed())
        XCTAssertTrue(FileManager.default.fileExists(atPath:path.path))
    }
    func testRFC6238PublicVector() throws {
        let sample="GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"
        for (instant,expected) in [(59,"287082"),(1111111109,"081804"),(1234567890,"005924"),(2000000000,"279037")] {
            XCTAssertTrue(try TOTP.code(secret:sample,time:Date(timeIntervalSince1970:Double(instant)))==expected)
        }
        XCTAssertThrowsError(try TOTP.key(from:"bad"))
    }
    func testDeviceBoundSingleUse() throws {
        let phone=P256.Signing.PrivateKey(), other=P256.Signing.PrivateKey()
        var r=Records(); try r.upsert(example()); r.enableAway=true
        r.phone=Pairing(credential:"fixture",publicKey:"fixture",deviceKey:phone.publicKey.x963Representation.url64,site:"https://vault.example")
        let shelf=AwayShelf()
        try shelf.arm(r)
        func query(_ task:String="Check the invoice",host:String="https://login.orchard.example") throws -> LoginRequest {
            try LoginRequest(id:UUID().uuidString,origin:host,alias:"Studio",task:task)
        }
        XCTAssertThrowsError(try shelf.begin(query(host:"https://another.example")))
        let req=try query(), details=try shelf.begin(req)
        XCTAssertThrowsError(try shelf.begin(query()))
        XCTAssertFalse(String(decoding:details.signed,as:UTF8.self).contains("Private note"))
        let signature=try phone.signature(for:details.signed).rawRepresentation.url64
        XCTAssertThrowsError(try shelf.consume(id:req.id,signature:other.signature(for:details.signed).rawRepresentation.url64))
        XCTAssertThrowsError(try shelf.consume(id:req.id,signature:signature))
        let changed=try shelf.begin(query("Other task"))
        XCTAssertThrowsError(try shelf.consume(id:changed.request.id,signature:signature))
        let expired=try shelf.begin(query(),monotonic:0)
        XCTAssertThrowsError(try shelf.consume(id:expired.request.id,signature:phone.signature(for:expired.signed).rawRepresentation.url64,monotonic:120))
        let ok=try shelf.begin(query())
        let proof=try phone.signature(for:ok.signed).rawRepresentation.url64
        let output=try shelf.consume(id:ok.request.id,signature:proof)
        XCTAssertTrue(output.1.password==example().password)
        XCTAssertThrowsError(try shelf.consume(id:ok.request.id,signature:proof))
        let pending=try shelf.begin(query())
        shelf.disarm()
        XCTAssertThrowsError(try shelf.consume(id:pending.request.id,signature:phone.signature(for:pending.signed).rawRepresentation.url64))
    }
    func testMultipleAccountChoiceBindsOneAccount() throws {
        let phone=P256.Signing.PrivateKey()
        var r=Records();r.enableAway=true
        r.phone=Pairing(credential:"fixture",publicKey:"fixture",deviceKey:phone.publicKey.x963Representation.url64,site:"https://vault.example")
        var a=example(),b=example()
        a.alias="First";b.alias="Second";b.username="other@example.test";b.factors=[.sms]
        try r.upsert(a);try r.upsert(b)
        let shelf=AwayShelf()
        try shelf.arm(r)
        let req=try LoginRequest(id:UUID().uuidString,origin:a.origin!,alias:"",task:"Find the invoice")
        XCTAssertThrowsError(try shelf.begin(req))
        let first=try shelf.choices(req)
        XCTAssertEqual(first.map(\.account),["First","Second"])
        XCTAssertNotEqual(first[0].nonce,first[1].nonce)
        XCTAssertEqual(first[1].factors,["SMS"])
        let proof=try phone.signature(for:first[1].signed).rawRepresentation.url64
        XCTAssertThrowsError(try shelf.consume(id:req.id,signature:proof,choice:0))
        XCTAssertThrowsError(try shelf.consume(id:req.id,signature:proof,choice:1))
        let next=try shelf.choices(req)
        let fresh=try phone.signature(for:next[1].signed).rawRepresentation.url64
        XCTAssertEqual(try shelf.consume(id:req.id,signature:fresh,choice:1).0,b.id)
        XCTAssertThrowsError(try shelf.consume(id:req.id,signature:fresh,choice:1))
        let exact=try LoginRequest(id:UUID().uuidString,origin:a.origin!,alias:"First",task:"Find the invoice")
        XCTAssertEqual(try shelf.choices(exact).count,1)
    }
    func testPracticeIsIsolatedAndStillRequiresApproval() throws {
        var data=Records()
        var manual=example();manual.url=Practice.origin+"/sign-in"
        XCTAssertThrowsError(try data.upsert(manual))
        manual.verifiedSite=false
        try data.upsert(manual)
        XCTAssertEqual(data.availableForRequests.count,1)
        XCTAssertTrue(data.availableForRequests.first?.id==Practice.login.id)
        XCTAssertFalse(data.portable().entries.contains{$0.id==Practice.login.id})
        let pair=P256.Signing.PrivateKey()
        data.enableAway=true;data.phone=Pairing(credential:"virtual",publicKey:"virtual",deviceKey:pair.publicKey.x963Representation.url64,site:"https://phone.example")
        let shelf=AwayShelf();try shelf.arm(data)
        XCTAssertEqual(shelf.count,0)
        let r=try LoginRequest(id:UUID().uuidString,origin:Practice.origin,alias:"",task:"Practice")
        _=try shelf.begin(r)
        XCTAssertThrowsError(try shelf.consume(id:r.id,signature:""))
        let challenge=try shelf.begin(r)
        let proof=try pair.signature(for:challenge.signed).rawRepresentation.url64
        let (id,login)=try shelf.consume(id:r.id,signature:proof)
        XCTAssertEqual(id,Practice.login.id);XCTAssertTrue(login.password != manual.password)
    }
    func testFileSafety() throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try PrivateFiles.prepare(dir);defer {try? FileManager.default.removeItem(at:dir)}
        let f=dir.appendingPathComponent("example"),s=dir.appendingPathComponent("link")
        try PrivateFiles.write(Data("example".utf8),to:f,createOnly:true)
        XCTAssertThrowsError(try PrivateFiles.write(Data(),to:f,createOnly:true))
        try FileManager.default.createSymbolicLink(at:s,withDestinationURL:f)
        XCTAssertThrowsError(try PrivateFiles.read(s))
        XCTAssertThrowsError(try PrivateFiles.read(f,max:4))
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath:f.path)[.posixPermissions] as? NSNumber)?.intValue,384)
    }
}

