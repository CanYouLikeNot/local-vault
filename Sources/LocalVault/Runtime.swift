import Foundation
import AppKit
import VaultCore
import Security
import Darwin

typealias Message = [String:Any]

enum Runtime {
    static var root:URL {Bundle.main.bundleURL}
    static var node:URL {root.appendingPathComponent("Contents/Helpers/node")}
    static var web:URL {root.appendingPathComponent("Contents/Resources/Browser")}
    static var clean:[String:String] {
        ["HOME":FileManager.default.homeDirectoryForCurrentUser.path,"LANG":"en_GB.UTF-8",
         "PATH":"/usr/bin:/bin:/usr/sbin:/sbin","TMPDIR":FileManager.default.temporaryDirectory.path,
         "NODE_NO_WARNINGS":"1","USER":NSUserName()]
    }
    static func validate() throws {
        guard root.pathExtension=="app",FileManager.default.isExecutableFile(atPath:node.path) else {throw VaultFailure.untrusted}
        var code:SecStaticCode?
        guard SecStaticCodeCreateWithPath(root as CFURL,[],&code)==errSecSuccess,
              let code=code, SecStaticCodeCheckValidity(code,SecCSFlags(rawValue:kSecCSCheckAllArchitectures|kSecCSCheckNestedCode|kSecCSStrictValidate),nil)==errSecSuccess else {throw VaultFailure.untrusted}
    }
    static func stdio() -> Never {
        do {try validate()} catch {exit(2)}
        let args=[node.path,web.appendingPathComponent("mcp.mjs").path]
        let av=args.map{strdup($0)}+[nil]
        let env=clean.map{strdup($0.key+"="+$0.value)}+[nil]
        _=chdir(web.path)
        _=execve(node.path,av,env);exit(2)
    }
}

// Private pipes only. Output is delimited, capped JSON. Never forward diagnostics.
final class Worker {
    let task=Process()
    let input=Pipe(),output=Pipe()
    private var pending=Data()
    private let queue=DispatchQueue(label:"local.vault.pipe")
    private var closed=false
    private let browserWorker:Bool
    private var generation=UUID()
    private var handler: ((Message)->Void)?
    private var exited: (()->Void)?
    init(script:String,handler:@escaping (Message)->Void,onExit:@escaping ()->Void)throws{
        browserWorker=script=="worker.mjs"
        self.handler=handler;self.exited=onExit
        let gen=generation
        task.executableURL=Runtime.node
        task.arguments=[Runtime.web.appendingPathComponent(script).path]
        task.environment=Runtime.clean
        task.currentDirectoryURL=Runtime.web
        task.standardInput=input; task.standardOutput=output;task.standardError=FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler={ [weak self] handle in
            let bytes=handle.availableData
            if bytes.isEmpty {handle.readabilityHandler=nil;return}
            self?.consume(bytes,gen)
        }
        task.terminationHandler={ [weak self] _ in
            DispatchQueue.main.async {
                guard let self=self,!self.closed,self.generation==gen else{return}
                self.exited?()
            }
        }
        try task.run()
        input.fileHandleForReading.closeFile()
        output.fileHandleForWriting.closeFile()
    }
    private func consume(_ data:Data,_ gen:UUID) {
        queue.async { [weak self] in
            guard let self=self else{return}
            self.pending.append(data)
            if self.pending.count>1_000_000 {DispatchQueue.main.async{self.exited?()};return}
            while let nl=self.pending.firstIndex(of:10){
                let line=Data(self.pending[..<nl]);self.pending.removeSubrange(...nl)
                guard let entry=(try? JSONSerialization.jsonObject(with:line)) as? Message else {continue}
                DispatchQueue.main.async { [weak self] in
                    guard let self=self,!self.closed,self.generation==gen else{return}
                    self.handler?(entry)
                }
            }
        }
    }
    @discardableResult func send(_ packet:Message) -> Bool {
        guard !closed,task.isRunning,var data=try? JSONSerialization.data(withJSONObject:packet),
              data.count<900000 else{return false}
        data.append(10)
        let h=input.fileHandleForWriting
        let payload=data
        queue.async { [weak self] in
            do {try h.write(contentsOf:payload)}
            catch {DispatchQueue.main.async { [weak self] in self?.exited?() }}
        }
        return true
    }
    func stop(){
        if closed{return};closed=true;handler=nil;exited=nil
        output.fileHandleForReading.readabilityHandler=nil
        try? input.fileHandleForWriting.close()
        let process=task
        if process.isRunning {
            // Closing the input pipe starts the worker's own revocation path.
            // Sending SIGTERM at the same time also invokes Chrome's process
            // handlers, racing the explicit private context teardown.
            if !browserWorker {process.terminate()}
            let grace:TimeInterval=browserWorker ? 40:4
            DispatchQueue.global().asyncAfter(deadline:.now()+grace){
                if process.isRunning {kill(process.processIdentifier,SIGKILL)}
            }
        }
    }
    deinit{stop()}
}

enum AppMutex {
    static var fd:Int32 = -1
    static func acquire() -> Bool {
        let f=PrivateFiles.folder.appendingPathComponent("app.lock")
        fd=open(f.path,O_RDWR|O_CREAT|O_CLOEXEC|O_NOFOLLOW,0o600)
        return fd>=0 && flock(fd,LOCK_EX|LOCK_NB)==0
    }
}

extension Encodable {
    func message()throws->Message {
        let bytes=try JSONEncoder().encode(self)
        guard let obj=try JSONSerialization.jsonObject(with:bytes) as? Message else {throw VaultFailure.unavailable}
        return obj
    }
}

