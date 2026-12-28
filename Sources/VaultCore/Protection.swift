import Foundation
import CryptoKit
import LocalAuthentication
import Security

public enum PrivateFiles {
    public static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/LocalVault",isDirectory:true)
    }
    public static func prepare(_ dir: URL) throws {
        let fm=FileManager.default
        try fm.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let a = try fm.attributesOfItem(atPath:dir.path)
        guard a[.type] as? FileAttributeType == .typeDirectory,
              (a[.ownerAccountID] as? NSNumber)?.uint32Value == getuid() else { throw VaultFailure.notPrivate }
        try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:dir.path)
    }
    public static func read(_ url:URL, max:Int = 64*1024*1024,ownerOnly:Bool=false) throws -> Data {
        let h = open(url.path, O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC)
        guard h >= 0 else { throw VaultFailure.invalidFile }
        let file = FileHandle(fileDescriptor:h,closeOnDealloc:true)
        defer { try? file.close() }
        var info=stat()
        guard fstat(h,&info)==0, (info.st_mode & S_IFMT) == S_IFREG else { throw VaultFailure.invalidFile }
        guard !ownerOnly || (info.st_uid==getuid() && info.st_nlink==1) else { throw VaultFailure.notPrivate }
        guard info.st_size <= max else { throw VaultFailure.tooLarge }
        guard let d=try file.read(upToCount:max+1), !d.isEmpty, d.count <= max, d.count == info.st_size else { throw VaultFailure.invalidFile }
        return d
    }
    public static func write(_ d:Data,to target:URL,createOnly:Bool=false) throws {
        guard d.count <= 64*1024*1024 else { throw VaultFailure.tooLarge }
        let tmp=target.deletingLastPathComponent().appendingPathComponent(".lv-"+UUID().uuidString)
        let fd=open(tmp.path,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard fd >= 0 else { throw VaultFailure.notPrivate }
        defer { unlink(tmp.path) }
        let h=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        try h.write(contentsOf:d); try h.synchronize(); try h.close()
        if createOnly {
            guard link(tmp.path,target.path)==0 else { throw VaultFailure.stale }
        } else {
            guard rename(tmp.path,target.path)==0 else { throw VaultFailure.notPrivate }
        }
    }
}

public enum VaultCipher {
    private static let backupHeader=Data("LocalVaultBackup-1\n".utf8)
    static func pack(_ records:Records, key:SymmetricKey, header:Data) throws -> Data {
        try records.validate()
        var clear = try JSONEncoder().encode(records)
        defer { clear.resetBytes(in:0..<clear.count) }
        guard let sealed = try AES.GCM.seal(clear,using:key,authenticating:header).combined else { throw VaultFailure.invalidFile }
        return header+sealed
    }
    static func unpack(_ data:Data,key:SymmetricKey,header:Data) throws -> Records {
        guard data.starts(with:header), data.count > header.count+28 else { throw VaultFailure.invalidFile }
        let box=try AES.GCM.SealedBox(combined:Data(data.dropFirst(header.count)))
        var clear=try AES.GCM.open(box,using:key,authenticating:header)
        defer { clear.resetBytes(in:0..<clear.count) }
        let r=try JSONDecoder().decode(Records.self,from:clear)
        try r.validate(); return r
    }
    public static func backup(_ r:Records) throws -> (file:Data,key:String) {
        let k=SymmetricKey(size:.bits256)
        let encoded=k.withUnsafeBytes { Data($0).base64EncodedString() }
        let copy=r.portable()
        let file=try pack(copy,key:k,header:backupHeader)
        guard try unpack(file,key:k,header:backupHeader)==copy else { throw VaultFailure.invalidFile }
        return (file,encoded)
    }
    public static func recover(_ file:Data,key:String) throws -> Records {
        guard let bytes=Data(base64Encoded:key.trimmingCharacters(in:.whitespacesAndNewlines)),bytes.count==32 else { throw VaultFailure.badKey }
        do { return try unpack(file,key:SymmetricKey(data:bytes),header:backupHeader).portable() }
        catch let err as VaultFailure { throw err }
        catch { throw VaultFailure.badKey }
    }
    public static func checkBackup(_ file:Data,key:String,against current:Records) throws -> (count:Int,matches:Bool) {
        let recovered=try recover(file,key:key)
        var comparable=current.portable()
        comparable.revision=recovered.revision
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.sortedKeys]
        var a=try encoder.encode(recovered)
        defer {a.resetBytes(in:0..<a.count)}
        var b=try encoder.encode(comparable)
        defer {b.resetBytes(in:0..<b.count)}
        return (recovered.entries.count,a==b)
    }
}

public struct DeviceKey: Codable, Equatable {
    let protectedKey:Data
    let peer:Data
    let salt:Data
    private static let info=Data("LocalVault.Mac.File/1".utf8)
    static func make(context:LAContext) throws -> (DeviceKey,SymmetricKey) {
        guard SecureEnclave.isAvailable else { throw VaultFailure.noDevice }
        var error:Unmanaged<CFError>?
        guard let access=SecAccessControlCreateWithFlags(nil,kSecAttrAccessibleWhenUnlockedThisDeviceOnly,[.privateKeyUsage,.userPresence],&error) else {
            _=error?.takeRetainedValue(); throw VaultFailure.noDevice
        }
        context.localizedReason="Protect Local Vault with Touch ID or your Mac login password"
        let device=try SecureEnclave.P256.KeyAgreement.PrivateKey(compactRepresentable:false,accessControl:access,authenticationContext:context)
        let publicPeer=P256.KeyAgreement.PrivateKey().publicKey.x963Representation
        let salt=SymmetricKey(size:.bits256).withUnsafeBytes { Data($0) }
        let header=DeviceKey(protectedKey:device.dataRepresentation,peer:publicPeer,salt:salt)
        let key=try header.derive(device)
        return (header,key)
    }
    private func derive(_ privateKey:SecureEnclave.P256.KeyAgreement.PrivateKey) throws -> SymmetricKey {
        let shared=try privateKey.sharedSecretFromKeyAgreement(with:P256.KeyAgreement.PublicKey(x963Representation:peer))
        return shared.hkdfDerivedSymmetricKey(using:SHA256.self,salt:salt,sharedInfo:Self.info,outputByteCount:32)
    }
    func authenticate(reason:String,context c:LAContext) throws -> SymmetricKey {
        guard SecureEnclave.isAvailable, salt.count==32, peer.count==65, protectedKey.count<8192 else { throw VaultFailure.noDevice }
        c.localizedReason=reason
        let sk=try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation:protectedKey,authenticationContext:c)
        return try derive(sk)
    }
}

public final class Store {
    public let folder:URL
    public let url:URL
    private let rollback:URL
    private let magic=Data("LocalVaultMac-1\n".utf8)
    private var handle: (header:Data,key:SymmetricKey,device:DeviceKey,digest:Data)?
    public init(folder:URL=PrivateFiles.folder) {
        self.folder=folder; url=folder.appendingPathComponent("Records.lvault")
        rollback=folder.appendingPathComponent("BeforeImport.lvault")
    }
    public var exists:Bool { FileManager.default.fileExists(atPath:url.path) }
    public var unlocked:Bool { handle != nil }
    public func lock() { handle=nil }
    public struct Opening {
        fileprivate let target: URL
        fileprivate let creating: Bool
        fileprivate let records: Records
        fileprivate let header: Data
        fileprivate let key: SymmetricKey
        fileprivate let device: DeviceKey
        fileprivate let sealed: Data
    }
    /// Run on a separate, private Store. Preparation cannot create or publish a vault.
    public func prepareCreation(_ records:Records,context:LAContext) throws -> Opening {
        guard !exists else { throw VaultFailure.stale }
        let (device,key)=try DeviceKey.make(context:context)
        let header=magic+(try JSONEncoder().encode(device)).base64EncodedData()+Data([10])
        let d=try VaultCipher.pack(records,key:key,header:header)
        guard try VaultCipher.unpack(d,key:key,header:header)==records else { throw VaultFailure.invalidFile }
        return Opening(target:url,creating:true,records:records,header:header,key:key,device:device,sealed:d)
    }
    public func prepareUnlock(context:LAContext, startingPairing:Bool=false) throws -> Opening {
        let data=try PrivateFiles.read(url)
        guard data.starts(with:magic), let end=data.dropFirst(magic.count).prefix(16_384).firstIndex(of:10),
              let decoded=Data(base64Encoded:Data(data[magic.count..<end])) else { throw VaultFailure.invalidFile }
        let device=try JSONDecoder().decode(DeviceKey.self,from:decoded)
        let key=try device.authenticate(reason:startingPairing ? "Unlock Local Vault and start iPhone pairing for remote approvals" : "Unlock your local password vault",context:context)
        let header=Data(data[...end])
        let r=try VaultCipher.unpack(data,key:key,header:header)
        return Opening(target:url,creating:false,records:r,header:header,key:key,device:device,sealed:data)
    }
    /// Only the current, successful owner check can reach this commit on the UI actor.
    public func accept(_ opening:Opening) throws -> Records {
        guard opening.target==url, handle==nil else { throw VaultFailure.stale }
        if opening.creating {
            try PrivateFiles.prepare(folder)
            try PrivateFiles.write(opening.sealed,to:url,createOnly:true)
        } else {
            guard try PrivateFiles.read(url)==opening.sealed else { throw VaultFailure.stale }
        }
        handle=(opening.header,opening.key,opening.device,Data(SHA256.hash(data:opening.sealed)))
        return opening.records
    }
    public func verifier(_ reason:String) throws -> (LAContext) throws -> Void {
        guard let h=handle else { throw VaultFailure.locked }
        return { [key=h.key,device=h.device] context in
            guard try device.authenticate(reason:reason,context:context)==key else { throw VaultFailure.cancelled }
        }
    }
    public func save(_ r:Records,snapshot:Bool=false) throws {
        guard let h=handle else { throw VaultFailure.locked }
        let previous=try PrivateFiles.read(url)
        guard Data(SHA256.hash(data:previous))==h.digest else { throw VaultFailure.stale }
        let d=try VaultCipher.pack(r,key:h.key,header:h.header)
        guard try VaultCipher.unpack(d,key:h.key,header:h.header)==r else { throw VaultFailure.invalidFile }
        if snapshot {
            try PrivateFiles.write(previous,to:rollback)
            guard try PrivateFiles.read(rollback)==previous else { throw VaultFailure.invalidFile }
        }
        try PrivateFiles.write(d,to:url)
        handle?.digest=Data(SHA256.hash(data:d))
    }
    public func previousImport() throws -> Records {
        guard let h=handle else { throw VaultFailure.locked }
        return try VaultCipher.unpack(PrivateFiles.read(rollback),key:h.key,header:h.header)
    }
}
