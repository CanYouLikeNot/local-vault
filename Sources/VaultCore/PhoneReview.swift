import Foundation

/// Only the paired phone can confirm this exact saved version. The Mac editor's
/// local approval route and the per-site verification flag stay independent.
public struct PhoneReview: Codable, Equatable, Sendable {
    let revision: UUID
    let number: Int
}

extension Entry {
    /// Keep the original record intact. A query string or fragment from an
    /// export can contain a redirect or transient token, so never replay it.
    public var phoneSignInURL: String? {
        guard let host = origin, host != Practice.origin, host.utf8.count <= 253 else { return nil }
        let destination = String(url.prefix { $0 != "?" && $0 != "#" })
        guard Origin.of(destination) == host else { return nil }
        return destination
    }

    var canUsePhoneReview: Bool {
        !verifiedSite && !archived && !excluded && !password.isEmpty && phoneSignInURL != nil
    }

    // Imported titles, usernames, raw file names and notes never become labels.
    fileprivate var reviewPrefix: String {
        if source.hasPrefix("Apple-style CSV") { return "Apple login" }
        if source.hasPrefix("Google-style CSV") { return "Google login" }
        return "Saved login"
    }

    public var phoneLabel: String? {
        guard let review = phoneReview, review.revision == revision,
              (1...50_000).contains(review.number), canUsePhoneReview else { return nil }
        return "\(reviewPrefix) \(review.number)"
    }
    public mutating func clearPhoneReview() { phoneReview=nil }

    // Metadata edits can preserve a grant. A destination, credential, factor,
    // exclusion or archive change requires a new, explicit owner decision.
    mutating func preservePhoneReview(from old: Entry) {
        defer { if !canUsePhoneReview { phoneReview=nil } }
        guard let prior=old.phoneReview, prior==phoneReview, old.phoneLabel != nil,
              old.id==id, old.factors==factors,
              old.url.utf8.elementsEqual(url.utf8), old.username.utf8.elementsEqual(username.utf8),
              old.password.utf8.elementsEqual(password.utf8), old.otpSecret.utf8.elementsEqual(otpSecret.utf8),
              old.source==source else { phoneReview=nil;return }
        phoneReview=PhoneReview(revision:revision,number:prior.number)
    }
}

/// A local preview of exactly which existing records may prompt the phone.
/// It never includes future imports or a new pairing.
public struct PhoneReviewPlan {
    let base: UUID
    let pairedKey: String?
    let additions: [UUID:PhoneReview]
    public let included: Int
    public let needsWebsite: Int
    public let heldBack: Int
    public var count: Int { additions.count }
    public init(_ records: Records) {
        base=records.revision
        pairedKey=records.phone?.deviceKey
        var reserved=[String:Set<String>]()
        var next=[String:Int]()
        var current=0, missing=0, excess=0
        var output=[UUID:PhoneReview]()
        for item in records.entries where !item.archived {
            if item.phoneSignInURL==nil { missing+=1 }
            if let host=item.origin {
                if item.eligible { reserved[host,default:[]].insert(item.displayAlias.lowercased()) }
                if let label=item.phoneLabel {
                    reserved[host,default:[]].insert(label.lowercased())
                    current+=1
                }
            }
        }
        for item in records.entries where item.canUsePhoneReview && item.phoneLabel == nil {
            guard let host=item.origin else {continue}
            // Match the maximum number of choices accepted by the existing phone protocol.
            guard (reserved[host]?.count ?? 0)<100 else {excess+=1;continue}
            let stem=item.reviewPrefix.lowercased()
            let key=host+" "+stem
            var n=next[key] ?? 1
            while reserved[host]?.contains("\(stem) \(n)")==true { n+=1 }
            next[key]=n+1
            reserved[host,default:[]].insert("\(stem) \(n)")
            output[item.id]=PhoneReview(revision:item.revision,number:n)
        }
        included=current;needsWebsite=missing;heldBack=excess;additions=output
    }
}

extension Records {
    public mutating func includeForPhoneReview(_ plan: PhoneReviewPlan) throws {
        guard enableAway, let phone, plan.pairedKey == phone.deviceKey,
              revision==plan.base, plan.count>0,
              PhoneReviewPlan(self).additions == plan.additions else {throw VaultFailure.stale}
        for i in entries.indices {
            if let permission=plan.additions[entries[i].id] { entries[i].phoneReview=permission }
        }
        log("Included \(plan.count) logins for approval on the paired iPhone")
    }

    public mutating func clearPhoneReviews() {
        for i in entries.indices { entries[i].phoneReview=nil }
    }
}
