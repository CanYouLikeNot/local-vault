// Test target only. No access to an installed vault or network.
import Foundation
import CryptoKit

@main enum ApprovalInterop {
    static func write(_ response:[String:Any]) throws {
        var reply=try JSONSerialization.data(withJSONObject:response)
        reply.append(10)
        try FileHandle.standardOutput.write(contentsOf:reply)
    }
    static func read() throws -> [String:Any] {
        guard let line=readLine(),let value=try JSONSerialization.jsonObject(with:Data(line.utf8)) as? [String:Any] else {throw VaultFailure.invalidFile}
        return value
    }
    static func main(){
        do {
            let start=try read()
            guard let device=start["device"] as? String,let id=start["id"] as? String else {throw VaultFailure.unavailable}
            let review = start["review"] as? Bool == true
            var r=Records()
            for name in ["Personal","Studio"] {
                var e=Entry()
                e.name="Orchard";e.alias=name;e.verifiedSite=true
                if review && name=="Studio" {
                    e.verifiedSite=false
                    e.source="Google-style CSV · file 2 · row 3"
                }
                e.url="https://login.orchard.example/sign-in"
                e.username=name.lowercased()+"@example.test";e.password=Entry.generatedPassword()
                e.directions="Private directions placeholder";e.notes="Private note placeholder"
                e.factors=name=="Studio" ? [.localCode]:[.email]
                if name=="Studio" {e.otpSecret=String((0..<32).map { _ in "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567".randomElement()! })}
                try r.upsert(e)
            }
            r.enableAway=true
            r.phone=Pairing(credential:"virtual",publicKey:"virtual",deviceKey:device,site:"https://phone.vault.example")
            if review {
                try r.includeForPhoneReview(PhoneReviewPlan(r))
                guard r.allowed.count==1, r.entries[1].phoneLabel=="Google login 1" else {throw VaultFailure.unavailable}
            }
            let shelf=AwayShelf();try shelf.arm(r)
            let request=try LoginRequest(id:id,origin:"https://login.orchard.example",alias:"",task:"Read the latest fictional invoice.")
            let choices=try shelf.choices(request)
            try write(["choices":choices.map(\.encoded)])
            let answer=try read()
            guard let proof=answer["signature"] as? String,let choice=answer["choice"] as? Int else {throw VaultFailure.unavailable}
            let (entry,login)=try shelf.consume(id:id,signature:proof,choice:choice)
            guard entry==r.entries[1].id,login==AuthorisedLogin(r.entries[1]),
                  (try? shelf.consume(id:id,signature:proof,choice:choice))==nil else {throw VaultFailure.stale}
            // Synthetic transfer strictly between test processes.
            try write(["login":["username":login.username,"password":login.password,"url":login.url],
                       "code":try TOTP.code(secret:login.otpSecret,time:Date(timeIntervalSince1970:59))])
            shelf.disarm()
        }catch {exit(1)}
    }
}
