// Deliberately uses a new temporary folder. This never accepts an opening, even
// if OS authentication fails open. It cannot prompt for the owner's credentials.
import Foundation
import Security
import LocalAuthentication
import VaultCore

@main enum NoUI {
    @MainActor static func main() async {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("lv-no-ui-"+UUID().uuidString)
        let gate=OwnerCheck()
        let denied:Bool=await withCheckedContinuation { completion in
            gate.start(timeout:30,work:{context in
                context.interactionNotAllowed=true
                return try Store(folder:folder).prepareCreation(Records(),context:context)
            }){result in
                if case .failure(let error)=result {
                    let e=error as NSError
                    let denied=(e.domain==NSOSStatusErrorDomain && e.code==Int(errSecInteractionNotAllowed))
                        || (e.domain==LAError.errorDomain && e.code==LAError.notInteractive.rawValue)
                    if !denied{print("Unexpected refusal type",e.domain,e.code)}
                    completion.resume(returning:denied)
                }else{completion.resume(returning:false)}
            }
        }
        guard denied,!gate.running,!FileManager.default.fileExists(atPath:folder.path) else{exit(1)}
        print("Real Secure Enclave check refused without owner interaction. No vault folder or file written.")
    }
}
