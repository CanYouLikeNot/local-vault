import Foundation
import CryptoKit

public enum VaultFailure: Error, LocalizedError {
    case timedOut,batchSize,multipleUpdates
    case invalidFile, badKey, unsupported, noDevice, cancelled, locked, invalidEntry, stale, duplicate, invalidCSV, tooLarge, noHeader, empty, notPrivate, untrusted, unavailable
    public var errorDescription: String? {
        switch self {
        case .invalidFile: return "This file is damaged or is not a Local Vault file. Your existing vault is unchanged."
        case .badKey: return "Unable to authenticate this backup. Check the matching recovery key."
        case .unsupported: return "This vault version requires a newer app."
        case .noDevice: return "Secure Enclave protection is unavailable. No unprotected copy has been created."
        case .cancelled: return "Mac verification was cancelled. You can try again."
        case .timedOut: return "Mac verification timed out. Try again when you’re ready to use Touch ID or your Mac password."
        case .locked: return "Unlock Local Vault first."
        case .invalidEntry: return "Check the name, login URL and any authenticator settings."
        case .stale: return "The vault changed. Reopen this view and check the latest version."
        case .duplicate: return "An entry already uses this alias for that website. Choose another alias."
        case .invalidCSV: return "Check the CSV quoting and column count. Export in UTF-8 with one header row."
        case .tooLarge: return "The file is too large. Split it into smaller batches privately."
        case .noHeader: return "Map a password and a website or title column before continuing."
        case .batchSize: return "Choose 1–16 files, up to 16 MB each, 32 MB in total and 50,000 rows per import."
        case .multipleUpdates: return "Two choices would change the same saved login. Choose just one update."
        case .empty: return "There are no records to save."
        case .notPrivate: return "The vault folder could not be secured. Nothing was written."
        case .untrusted: return "The app or helper could not be verified. Sign-in is disabled."
        case .unavailable: return "This operation is unavailable. No credentials were released."
        }
    }
}

public enum Factor: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case email, sms, whatsapp, authenticator, localCode, securityKey, push, other
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .email: return "Email"
        case .sms: return "SMS"
        case .whatsapp: return "WhatsApp"
        case .authenticator: return "Phone authenticator"
        case .localCode: return "Local TOTP"
        case .securityKey: return "Passkey or security key"
        case .push: return "Approval notification"
        case .other: return "Other"
        }
    }
}

public enum Origin {
    // Only ordinary, explicit HTTPS domain names. Do not guess a login from a suffix match.
    public static func of(_ raw: String) -> String? {
        guard raw.utf8.count <= 2048, raw.lowercased().hasPrefix("https://"),
              !raw.contains("\\"), raw.unicodeScalars.allSatisfy({ $0.value > 32 && $0.value < 127 }),
              let components = URLComponents(string: raw), components.scheme?.lowercased() == "https",
              components.user == nil, components.password == nil,
              let host = components.host?.lowercased(), !host.hasSuffix("."), host.count <= 253,
              components.port == nil || components.port == 443 else { return nil }
        let parts = host.components(separatedBy: ".")
        guard parts.count >= 2, let last = parts.last, last.count > 1,
              last.allSatisfy({ $0.isLetter }), !["local","localhost","internal","home","arpa","onion"].contains(last),
              parts.allSatisfy({ !$0.hasPrefix("xn--") && !$0.isEmpty && $0.count <= 63 && !$0.hasPrefix("-") && !$0.hasSuffix("-") &&
                  $0.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) }) else { return nil }
        let authority = String(raw.dropFirst(8).prefix(while: { !"/?#".contains($0) })).lowercased()
        guard authority == host || authority == host + ":443" else { return nil }
        return "https://" + host
    }
}

// One volatile, generated account for the isolated onboarding example. Never saved or exported.
public enum Practice {
    public static let origin="https://demo.localvault.example"
    public static let login:Entry = {
        var e=Entry();e.name="Offline practice";e.alias="Practice"
        e.url=origin+"/sign-in";e.username="practice@example.test"
        e.password=Entry.generatedPassword();e.verifiedSite=true
        return e
    }()
}
public struct Entry: Identifiable, Codable, Equatable, Sendable {
    public var id = UUID()
    public var name = ""
    public var alias = ""
    public var url = ""
    public var username = ""
    public var password = ""
    public var notes = ""
    public var directions = ""
    public var tags = ""
    public var factors: [Factor] = []
    public var otpSecret = ""
    public var excluded = false
    public var archived = false
    public var verifiedSite = false
    // A revision-bound, paired-phone-only permission. Absent in older vaults.
    public internal(set) var phoneReview: PhoneReview?
    public var source = "Manual"
    public var modified = Date()
    public var revision = UUID()
    public var favourite = false
    public init() {}
    public var origin: String? { Origin.of(url) }
    public var displayAlias: String { alias.isEmpty ? name : alias }
    public var title: String { name.isEmpty ? (origin ?? "Saved login") : name }
    public var eligible: Bool { !archived && !password.isEmpty && verifiedSite && origin != nil && Self.safeLabel(displayAlias) }
    public static func safeLabel(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        value.utf8.count <= 80 && !value.contains("@") &&
        value.unicodeScalars.allSatisfy { $0.value >= 32 && $0.value <= 126 }
    }
    public func validated() throws -> Entry {
        var e = self
        e.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        e.alias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        e.url = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !e.name.isEmpty, e.name.utf8.count <= 512, e.url.utf8.count <= 4096,
              e.password.utf8.count <= 65_536, e.username.utf8.count <= 8192,
              e.directions.utf8.count <= 65_536, e.notes.utf8.count <= 131_072,
              e.tags.utf8.count <= 4096,
              !e.verifiedSite || (e.origin != Practice.origin && (e.eligible || (e.archived && e.origin != nil))) else { throw VaultFailure.invalidEntry }
        if e.factors.contains(.localCode) { _ = try TOTP.key(from: e.otpSecret) }
        if !e.factors.contains(.localCode) { e.otpSecret = "" }
        return e
    }
    public static func generatedPassword(length: Int = 24) -> String {
        let alphabet = Array("abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789!#$%&*+-=?_")
        var random = SystemRandomNumberGenerator()
        return String((0..<min(128, max(16,length))).map { _ in alphabet.randomElement(using: &random)! })
    }
}

/// Only an active QR invitation may be passed to the system AirDrop sheet.
/// Never accept a request URL, a file URL or an arbitrary share item here.
public enum PairInvitation {
    public static func link(_ raw: String, expires: Date, now: Date = Date()) -> URL? {
        guard expires > now, expires.timeIntervalSince(now) <= 181, raw.utf8.count < 340,
              raw.range(of: #"\Ahttps://[a-z0-9-]{1,63}(?:\.[a-z0-9-]{1,63})+\.ts\.net:9843/#pair\.[A-Za-z0-9_-]{43}\z"#, options:.regularExpression) != nil,
              let url=URL(string:raw), url.absoluteString==raw else { return nil }
        return url
    }
}

public struct Pairing: Codable, Equatable, Sendable {
    public var credential: String
    public var publicKey: String
    public var deviceKey: String
    public var site: String
    public var pairedAt: Date
    public init(credential: String, publicKey: String, deviceKey: String, site: String) {
        self.credential=credential; self.publicKey=publicKey; self.deviceKey=deviceKey; self.site=site; self.pairedAt=Date()
    }
}

public struct History: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var date = Date()
    public var event: String
    public var entryID: UUID?
    public init(_ event:String, _ entryID:UUID? = nil) { self.event=event; self.entryID=entryID }
}
public struct Records: Codable, Equatable, Sendable {
    public var version = 1
    public var revision = UUID()
    public var entries: [Entry] = []
    public var history: [History] = []
    public var useExclusions = false
    public var lockMinutes = 5
    public var phone: Pairing?
    public var enableAway = false
    public init() {}
    public mutating func log(_ event:String, _ entry:UUID? = nil) {
        history.insert(History(event, entry),at:0)
        if history.count > 250 { history.removeLast(history.count-250) }
        revision = UUID()
    }
    public mutating func upsert(_ input:Entry) throws {
        var entry = try input.validated()
        if entry.eligible && entries.contains(where: {
            $0.id != entry.id && ($0.eligible || $0.phoneLabel != nil) && $0.origin == entry.origin &&
            ($0.phoneLabel ?? $0.displayAlias).caseInsensitiveCompare(entry.displayAlias) == .orderedSame
        }) { throw VaultFailure.duplicate }
        entry.modified = Date()
        if let pos = entries.firstIndex(where: { $0.id == input.id }) {
            guard entries[pos].revision == input.revision else { throw VaultFailure.stale }
            let previous = entries[pos]
            entry.revision = UUID()
            entry.preservePhoneReview(from: previous)
            entries[pos] = entry
            log("Updated login", entry.id)
        } else {
            entry.phoneReview=nil
            entries.append(entry); log("Added login", entry.id)
        }
    }
    public var allowed: [Entry] { entries.filter { $0.eligible && $0.origin != Practice.origin && !(useExclusions && $0.excluded) } }
    public var availableForRequests: [Entry] { allowed + [Practice.login] }
    public func portable() -> Records {
        var r = self
        r.phone = nil; r.enableAway = false; r.history = []
        for i in r.entries.indices { r.entries[i].verifiedSite = false; r.entries[i].phoneReview=nil }
        r.revision=UUID()
        return r
    }
    public func validate() throws {
        guard version == 1 else { throw VaultFailure.unsupported }
        guard entries.count <= 50_000, Set(entries.map(\.id)).count == entries.count,
              (1...60).contains(lockMinutes), history.count <= 250 else { throw VaultFailure.invalidFile }
        for e in entries { _ = try e.validated() }
    }
}

// Local enrolment supports the common six-digit, 30-second SHA-1 profile only.
public enum TOTP {
    public static func key(from raw: String) throws -> SymmetricKey {
        let alphabet=Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567".utf8)
        let input = raw.uppercased().filter { $0 != " " && $0 != "-" }
        let cleaned = input.prefix(while: { $0 != "=" })
        guard input.count <= 256, input.dropFirst(cleaned.count).allSatisfy({ $0 == "=" }),
              [0,2,4,5,7].contains(cleaned.count % 8) else { throw VaultFailure.invalidEntry }
        var value: UInt32=0, bits=0, data=Data()
        for ch in cleaned.utf8 {
            guard let n = alphabet.firstIndex(of: ch) else { throw VaultFailure.invalidEntry }
            value = (value << 5) | UInt32(n); bits += 5
            if bits >= 8 { bits -= 8; data.append(UInt8(truncatingIfNeeded: value >> bits)) }
        }
        guard data.count >= 16, value & ((1 << bits)-1) == 0 else { throw VaultFailure.invalidEntry }
        return SymmetricKey(data:data)
    }
    public static func code(secret: String, time: Date = Date()) throws -> String {
        var counter = UInt64(max(0,time.timeIntervalSince1970)/30).bigEndian
        let message = withUnsafeBytes(of:&counter) { Data($0) }
        let digest = Array(HMAC<Insecure.SHA1>.authenticationCode(for:message,using:try key(from: secret)))
        let o = Int(digest[19]&15)
        let number = digest[o...(o+3)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) } & 0x7fffffff
        return String(format:"%06u",number%1_000_000)
    }
}

