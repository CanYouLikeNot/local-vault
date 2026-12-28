import Foundation
import CryptoKit

public extension Data {
    var url64:String { base64EncodedString().replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"") }
    init?(url64 s:String) {
        let b=s.replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
        self.init(base64Encoded:b+String(repeating:"=",count:(4-b.count%4)%4))
    }
    static func challenge() -> String {
        SymmetricKey(size:.bits256).withUnsafeBytes { Data($0).url64 }
    }
}

public struct LoginRequest: Codable, Identifiable, Equatable {
    public let id:String
    public let origin:String
    public let alias:String
    public let task:String
    public init(id:String, origin:String, alias:String, task:String) throws {
        guard UUID(uuidString:id) != nil, let exact=Origin.of(origin),exact == origin,
              alias.isEmpty || Entry.safeLabel(alias), !task.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              task.utf8.count<=320, task.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !CharacterSet.illegalCharacters.contains($0) && !(0x202A...0x202E).contains($0.value) && !(0x2066...0x2069).contains($0.value) }) else { throw VaultFailure.unavailable }
        self.id=id;self.origin=origin;self.alias=alias;self.task=task
    }
}

public struct ApprovalDetails: Codable, Equatable {
    public let request:LoginRequest
    public let account:String
    public let factors:[String]
    public let revision:UUID
    public let nonce:String
    public let purpose:String
    public let expires:Int
    public let maxMinutes:Int
    public let confirmWebsite:Bool?
    var signed:Data {
        let writer=JSONEncoder();writer.outputFormatting=[.sortedKeys, .withoutEscapingSlashes]
        return (try? writer.encode(self)) ?? Data()
    }
    public var encoded:String { signed.url64 }
}

public struct AuthorisedLogin: Codable, Equatable {
    public let url:String
    public let username:String
    public let password:String
    public let factors:[Factor]
    public let otpSecret:String
    public init(_ e:Entry){
        url=e.url;username=e.username;password=e.password;factors=e.factors;otpSecret=e.otpSecret
    }
}

// This store dies with the app. The ordinary UI, notes and device key are discarded on lock.
// A production login is reachable here only through consume(), with a fresh signature.
public final class AwayShelf {
    private struct Slot {
        let id:UUID, revision:UUID, origin:String, alias:String, factors:[String], box:AES.GCM.SealedBox
        let confirmWebsite:Bool
    }
    private struct Challenge { let details:ApprovalDetails, deadline:TimeInterval, slot:Slot }
    private var slotKey:SymmetricKey?
    private var slots:[Slot]=[]
    private var device:P256.Signing.PublicKey?
    private var pending:[Challenge]=[]
    public var count:Int { slots.filter{$0.origin != Practice.origin}.count }
    public var armed:Bool { device != nil && slotKey != nil }
    public init() {}
    public func disarm() { cancel();slots.removeAll();slotKey=nil;device=nil }
    public func cancel() { pending.removeAll() }
    public func arm(_ records:Records) throws {
        disarm()
        guard records.enableAway, let phone=records.phone,
              let pub=Data(url64:phone.deviceKey) else { throw VaultFailure.unavailable }
        let publicKey=try P256.Signing.PublicKey(x963Representation:pub)
        let sk=SymmetricKey(size:.bits256)
        let items=try (records.availableForRequests + records.entries.filter { $0.phoneLabel != nil }).map { item -> Slot in
            guard let origin=item.origin else { throw VaultFailure.invalidEntry }
            let phoneLabel=item.phoneLabel
            var e=item
            if phoneLabel != nil {
                guard let signInURL=item.phoneSignInURL else {throw VaultFailure.invalidEntry}
                e.url=signInURL
            }
            var clear=try JSONEncoder().encode(AuthorisedLogin(e))
            defer { clear.resetBytes(in:0..<clear.count) }
            let box=try AES.GCM.seal(clear,using:sk,authenticating:Data(e.revision.uuidString.utf8))
            return Slot(id:e.id,revision:e.revision,origin:origin,alias:phoneLabel ?? e.displayAlias,
                        factors:e.factors.map(\.label),box:box,confirmWebsite:phoneLabel != nil)
        }
        device=publicKey; slotKey=sk;slots=items
    }
    public func begin(_ request: LoginRequest, now:Date=Date(), monotonic:TimeInterval=ProcessInfo.processInfo.systemUptime) throws -> ApprovalDetails {
        guard pending.isEmpty else { throw VaultFailure.unavailable }
        let options=try choices(request,now:now,monotonic:monotonic)
        guard options.count==1,let first=options.first else {cancel(); throw VaultFailure.unavailable}
        return first
    }
    // Each choice has a different signed revision and nonce. None of these is sent through MCP.
    public func choices(_ request: LoginRequest, now:Date=Date(), monotonic:TimeInterval=ProcessInfo.processInfo.systemUptime) throws -> [ApprovalDetails] {
        guard armed,pending.isEmpty else { throw VaultFailure.unavailable }
        // The agent cannot narrow a phone-only choice by guessing an account label.
        let found=slots.filter { $0.origin==request.origin && (request.alias.isEmpty || (!$0.confirmWebsite && $0.alias.caseInsensitiveCompare(request.alias) == .orderedSame)) }
        guard !found.isEmpty,found.count<=100, Set(found.map{$0.alias.lowercased()}).count==found.count else { throw VaultFailure.unavailable }
        pending=try found.map { slot in
            let details=ApprovalDetails(request:request,account:slot.alias,factors:slot.factors,revision:slot.revision,nonce:Data.challenge(),purpose:"LocalVault.approve.v1",expires:Int(now.timeIntervalSince1970)+120,maxMinutes:15,confirmWebsite:slot.confirmWebsite ? true:nil)
            guard !details.signed.isEmpty else { throw VaultFailure.unavailable }
            return Challenge(details:details,deadline:monotonic+120,slot:slot)
        }
        return pending.map(\.details)
    }
    public func consume(id:String, signature:String, choice:Int=0, now:Date=Date(),monotonic:TimeInterval=ProcessInfo.processInfo.systemUptime) throws -> (UUID,AuthorisedLogin) {
        guard pending.first?.details.request.id == id else { throw VaultFailure.stale }
        defer {cancel()}
        guard pending.indices.contains(choice) else {throw VaultFailure.stale}
        let item=pending[choice]
        guard let phone=device, let key=slotKey, monotonic < item.deadline,
              Int(now.timeIntervalSince1970)<item.details.expires,
              let bytes=Data(url64:signature),bytes.count==64,
              let proof=try? P256.Signing.ECDSASignature(rawRepresentation:bytes),
              phone.isValidSignature(proof,for:item.details.signed) else { throw VaultFailure.untrusted }
        var data=try AES.GCM.open(item.slot.box,using:key,authenticating:Data(item.slot.revision.uuidString.utf8))
        defer { data.resetBytes(in:0..<data.count) }
        let entry=try JSONDecoder().decode(AuthorisedLogin.self,from:data)
        guard Origin.of(entry.url)==item.details.request.origin else { throw VaultFailure.untrusted }
        return (item.slot.id,entry)
    }
}

