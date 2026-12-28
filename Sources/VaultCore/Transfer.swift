import Foundation
import CryptoKit
import Darwin

/// One optional temporary disk image, separate from the vault. It is created only
/// on explicit request. The receipt is non-secret and cannot reopen the image.
public struct VaultTransfer: Sendable {
    public enum State: Equatable, Sendable { case empty, mounted, detached, uncertain }
    public enum Failure: Error { case unavailable, unexpected, busy }
    private struct Receipt: Codable {
        let id: UUID
        let file: UInt64
        let device: Int32
    }
    private struct Attachment {
        let disk:String
        let volume:String?
        let path:String?
    }
    private typealias Plist = [String:Any]
    private let root:URL
    private var receipt:URL {root.appendingPathComponent("Transfer.json")}
    public var mount:URL {root.appendingPathComponent("Exports",isDirectory:true)}
    private func image(_ id:UUID)->URL {root.appendingPathComponent("Temporary-\(id.uuidString).dmg")}
    private let volume="Vault Transfer"
    private let disk="/usr/sbin/diskutil",hdi="/usr/bin/hdiutil"

    public init(base:URL=PrivateFiles.folder){
        root=base.resolvingSymlinksInPath().appendingPathComponent("Transfer.noindex",isDirectory:true)
    }
    private func metadata(_ url:URL,dir:Bool=false) throws -> stat {
        var data=stat()
        guard lstat(url.path,&data)==0,data.st_uid==getuid(),data.st_mode & 0o077 == 0,
              data.st_mode & S_IFMT == (dir ? S_IFDIR:S_IFREG),dir || data.st_nlink==1 else {
            throw Failure.unexpected
        }
        return data
    }
    private func load()throws->Receipt{
        _=try metadata(root,dir:true)
        _=try metadata(receipt)
        let r=try JSONDecoder().decode(Receipt.self,from:PrivateFiles.read(receipt,max:1024))
        let data=try metadata(image(r.id))
        guard data.st_ino==r.file,data.st_dev==r.device else{throw Failure.unexpected}
        return r
    }
    // Fixed executables and arguments. Passphrases only cross an anonymous pipe.
    // Keep stdout (including other attachment metadata) in memory, never in logs.
    private func run(_ executable:String,_ args:[String],input:Data?=nil,plist:Bool=true)throws->Plist{
        let p=Process()
        p.executableURL=URL(fileURLWithPath:executable);p.arguments=args
        p.environment=["PATH":"/usr/bin:/bin:/usr/sbin:/sbin","LANG":"C",
                       "HOME":FileManager.default.homeDirectoryForCurrentUser.path]
        p.currentDirectoryURL=URL(fileURLWithPath:"/")
        let incoming=Pipe(),outgoing=Pipe()
        p.standardOutput=plist ? outgoing:FileHandle.nullDevice
        p.standardError=FileHandle.nullDevice
        p.standardInput=input==nil ? FileHandle.nullDevice:incoming
        try p.run()
        let stop=DispatchWorkItem{if p.isRunning {p.terminate()}}
        DispatchQueue.global().asyncAfter(deadline:.now()+45,execute:stop)
        defer{stop.cancel()}
        if let input{
            do{try incoming.fileHandleForWriting.write(contentsOf:input)}
            catch{try? incoming.fileHandleForWriting.close();if p.isRunning{p.terminate()};throw Failure.unavailable}
            try incoming.fileHandleForWriting.close()
        }
        let output=plist ? try outgoing.fileHandleForReading.readToEnd():nil
        p.waitUntilExit()
        guard p.terminationStatus==0 else{throw Failure.unavailable}
        guard plist else{return [:]}
        guard let output,let value=try PropertyListSerialization.propertyList(from:output,format:nil) as? Plist else{throw Failure.unexpected}
        return value
    }
    private func encrypted(_ url:URL)throws->Bool{
        try run(hdi,["isencrypted","-plist",url.path])["encrypted"] as? Bool == true
    }
    // hdiutil can report /var where diskutil reports /private/var. Require the
    // same file name, device and inode, and reject a symbolic final component.
    private func same(_ path:String?,_ target:URL)->Bool{
        guard let path,path.hasPrefix("/"),path.hasSuffix("/"+target.lastPathComponent) else{return false}
        var first=stat(),second=stat()
        return lstat(path,&first)==0 && lstat(target.path,&second)==0 &&
            first.st_mode & S_IFMT != S_IFLNK && first.st_dev==second.st_dev && first.st_ino==second.st_ino
    }
    private func attachment(_ url:URL)throws->Attachment?{
        guard let images=try run(hdi,["info","-plist"])["images"] as? [Plist] else{throw Failure.unexpected}
        let matches=images.filter{same($0["image-path"] as? String,url)}
        if matches.isEmpty{return nil}
        guard matches.count==1,matches[0]["image-encrypted"] as? Bool==true,
              (matches[0]["owner-uid"] as? NSNumber)?.uint32Value==getuid(),
              let nodes=matches[0]["system-entities"] as? [Plist],
              let disk=nodes.first?["dev-entry"] as? String,
              disk.range(of:"^/dev/disk[0-9]+$",options:.regularExpression) != nil else {throw Failure.unexpected}
        let mounted=nodes.filter{$0["mount-point"] != nil}
        guard mounted.count<=1 else{throw Failure.unexpected}
        return Attachment(disk:disk,volume:mounted.first?["dev-entry"] as? String,path:mounted.first?["mount-point"] as? String)
    }
    private func validate(_ a:Attachment)throws{
        guard same(a.path,mount),let device=a.volume else{throw Failure.unexpected}
        let info=try run(disk,["info","-plist",mount.path])
        guard same(info["MountPoint"] as? String,mount),info["VolumeName"] as? String==volume,
              info["FilesystemType"] as? String=="apfs",let id=info["DeviceIdentifier"] as? String,
              device=="/dev/"+id else{throw Failure.unexpected}
        let outer=try metadata(root,dir:true),inner=try metadata(mount,dir:true)
        let flags=UInt32(MNT_NODEV|MNT_NOSUID|MNT_NOEXEC)
        var fs=statfs()
        guard outer.st_dev != inner.st_dev,statfs(mount.path,&fs)==0,fs.f_flags & flags == flags else {
            throw Failure.unexpected
        }
    }
    public func inspect()throws->State{
        var data=stat()
        if lstat(root.path,&data) != 0 && errno==ENOENT {return .empty}
        let r=try load(),path=image(r.id)
        // isencrypted requires exclusive access. While attached, hdiutil info
        // supplies the encryption flag for this exact image and owning UID.
        guard let a=try attachment(path) else{
            guard try encrypted(path),!FileManager.default.fileExists(atPath:mount.path) else{throw Failure.unexpected}
            return .detached
        }
        try validate(a)
        return .mounted
    }
    public func create()throws{
        guard try inspect() == .empty,mkdir(root.path,0o700)==0 else{throw Failure.unexpected}
        let id=UUID(),path=image(id)
        var recorded=false
        do{
            _=try metadata(root,dir:true)
            var location=root,values=URLResourceValues()
            values.isExcludedFromBackup=true
            try location.setResourceValues(values)
            var phrase=SymmetricKey(size:.bits256).withUnsafeBytes{Data($0).base64EncodedData()}
            phrase.append(10)
            defer{phrase.resetBytes(in:0..<phrase.count)}
            _=try run(disk,["image","create","blank","--size","128m","--fs","APFS","--volumeName",volume,
                            "--encrypt","--stdinpassphrase",path.path],input:phrase,plist:false)
            guard chmod(path.path,0o600)==0 else{throw Failure.unavailable}
            let data=try metadata(path)
            guard try encrypted(path) else{throw Failure.unexpected}
            let r=Receipt(id:id,file:data.st_ino,device:data.st_dev)
            try PrivateFiles.write(JSONEncoder().encode(r),to:receipt,createOnly:true)
            recorded=true
            _=try run(disk,["image","attach","--stdinpassphrase","--plist","--mountPoint",mount.path,
                            "--mountOptions","nodev,nosuid,noexec",path.path],input:phrase)
            guard let a=try attachment(path),same(a.path,mount),chmod(mount.path,0o700)==0 else{throw Failure.unexpected}
            try validate(a)
            try PrivateFiles.write(Data(),to:mount.appendingPathComponent(".metadata_never_index"),createOnly:true)
            var exports=mount
            try exports.setResourceValues(values)
        }catch{
            // Only discard our newly created, never offered, empty test surface.
            // A previously mounted transfer is never removed by create().
            if recorded,let r=try? load(),r.id==id {
                if let a=try? attachment(path),same(a.path,mount) {
                    _=try? run(hdi,["detach",a.disk],plist:false)
                }
                try? removeDetached(r)
            }else if !recorded {
                if (try? metadata(path)) != nil {unlink(path.path)}
                rmdir(root.path)
            }
            throw error
        }
    }
    /// Call only after an explicit owner confirmation, never on lock or quit.
    public func ejectConfirmed()throws{
        let r=try load(),path=image(r.id)
        if let a=try attachment(path){
            try validate(a)
            guard try load().id==r.id,try attachment(path)?.disk==a.disk else{throw Failure.unexpected}
            do{_=try run(hdi,["detach",a.disk],plist:false)}catch{throw Failure.busy}
        }
        try removeDetached(r)
    }
    private func removeDetached(_ r:Receipt)throws{
        let path=image(r.id)
        guard try attachment(path)==nil,try encrypted(path),try load().id==r.id,!FileManager.default.fileExists(atPath:mount.path) else{throw Failure.unexpected}
        guard unlink(path.path)==0,unlink(receipt.path)==0,rmdir(root.path)==0 else{throw Failure.unexpected}
    }
}
