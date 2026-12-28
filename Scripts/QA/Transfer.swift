// Disposable, deliberately selected QA only. No live user directory, no user files.
import Foundation
import VaultCore
import Darwin

@main enum TransferTest {
    static func main() throws{
        signal(SIGPIPE,SIG_IGN)
        let base=FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("lv-transfer-test-"+UUID().uuidString,isDirectory:true)
        try PrivateFiles.prepare(base)
        let transfer=VaultTransfer(base:base)
        defer{rmdir(base.path)}
        guard try transfer.inspect() == .empty else{exit(2)}
        do{
            try transfer.create()
            guard try transfer.inspect() == .mounted else{throw VaultTransfer.Failure.unexpected}
            print("ENCRYPTED_APFS_MOUNT_OK")
            let url=transfer.mount.appendingPathComponent("fictional.csv")
            let csv=Data("name,url,username,password,note\nDemo,https://demo.example/,fixture,fictional,\n".utf8)
            try PrivateFiles.write(csv,to:url,createOnly:true)
            let review=try ImportBatch(urls:[url])
            guard review.total==1 else{throw VaultTransfer.Failure.unexpected}
            do{try transfer.create();exit(3)}catch{}
            let again=VaultTransfer(base:base)
            guard try again.inspect() == .mounted,try PrivateFiles.read(url)==csv else{throw VaultTransfer.Failure.unexpected}
            print("RELAUNCH_PRESERVED_EXISTING_FILE")
            try again.ejectConfirmed()
            guard try transfer.inspect() == .empty,!FileManager.default.fileExists(atPath:url.path) else{throw VaultTransfer.Failure.unexpected}
            print("TEST_VOLUME_DETACHED_AND_TEMP_IMAGE_CLEARED")
        }catch{
            print("TEST_FAILURE",String(describing:type(of:error)),base.lastPathComponent)
            if let state=try? transfer.inspect(),state == .mounted || state == .detached {try? transfer.ejectConfirmed()}
            exit(4)
        }
    }
}
