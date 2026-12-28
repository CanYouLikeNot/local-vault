// Isolated hardware test. Never reads or creates a vault and cannot show an authentication prompt.
import Foundation
import CryptoKit
import LocalAuthentication
import Security

guard SecureEnclave.isAvailable else {print("Secure Enclave unavailable");exit(2)}
let c=LAContext()
c.interactionNotAllowed=true
c.touchIDAuthenticationAllowableReuseDuration=0
defer {c.invalidate()}
var failure:Unmanaged<CFError>?
guard let access=SecAccessControlCreateWithFlags(nil,kSecAttrAccessibleWhenUnlockedThisDeviceOnly,[.privateKeyUsage,.userPresence],&failure) else {
    print("Access control unavailable");exit(3)
}
var stage="creating a new disposable protected key"
do{
    let hardware=try SecureEnclave.P256.KeyAgreement.PrivateKey(compactRepresentable:false,accessControl:access,authenticationContext:c)
    print("Created a disposable hardware key with user presence required.")
    stage="loading its protected representation"
    let copy=try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation:hardware.dataRepresentation,authenticationContext:c)
    stage="using the disposable key with prompts prohibited"
    _=try copy.sharedSecretFromKeyAgreement(with:P256.KeyAgreement.PrivateKey().publicKey)
    print("Unexpected access without a prompt");exit(4)
}catch{
    let e=error as NSError
    print("Blocked while",stage,"with code",e.domain,e.code)
    guard stage.hasPrefix("using"), (e.code==Int(errSecInteractionNotAllowed)||e.code==LAError.notInteractive.rawValue) else{exit(5)}
}
