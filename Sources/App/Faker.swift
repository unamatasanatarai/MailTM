import Foundation

/// Tiny built-in faker: realistic-looking mailbox names and strong random passwords.
/// Uses SystemRandomNumberGenerator, which is a CSPRNG on macOS.
enum Faker {
    private static let firstNames = [
        "adam", "alex", "alice", "amelia", "anna", "ben", "carla", "chris", "clara", "daniel",
        "david", "diana", "edward", "elena", "emily", "eric", "eva", "felix", "fiona", "frank",
        "george", "grace", "hannah", "harry", "helen", "ian", "isabel", "jack", "jacob", "jane",
        "jason", "julia", "kate", "kevin", "laura", "leo", "lily", "lucas", "lucy", "maria",
        "mark", "martin", "max", "mia", "nathan", "nina", "oliver", "olivia", "oscar", "paul",
        "peter", "rachel", "robert", "rose", "ryan", "sam", "sara", "simon", "sophie", "thomas",
        "tom", "victor", "violet", "will", "zoe"
    ]
    private static let lastNames = [
        "adams", "baker", "bell", "brooks", "brown", "carter", "clark", "collins", "cook", "cooper",
        "davis", "edwards", "evans", "fisher", "foster", "gray", "green", "hall", "harris", "hayes",
        "hill", "hughes", "jackson", "james", "johnson", "kelly", "king", "lee", "lewis", "martin",
        "miller", "mitchell", "moore", "morgan", "morris", "murphy", "nelson", "parker", "perry", "phillips",
        "price", "reed", "reyes", "richards", "roberts", "ross", "russell", "scott", "shaw", "smith",
        "stewart", "taylor", "thompson", "turner", "walker", "ward", "watson", "white", "wilson", "wood",
        "wright", "young"
    ]

    /// e.g. "laura.hughes84", "tparker", "simon_wood1991", "ewatson.27"
    static func username() -> String {
        let f = firstNames.randomElement()!, l = lastNames.randomElement()!
        let n2 = Int.random(in: 10...99), year = Int.random(in: 1965...2004)
        switch Int.random(in: 0..<6) {
        case 0: return "\(f).\(l)\(n2)"
        case 1: return "\(f.prefix(1))\(l)\(n2)"
        case 2: return "\(f)_\(l)\(year)"
        case 3: return "\(l).\(f)\(n2)"
        case 4: return "\(f)\(l.prefix(1))\(year)"
        default: return "\(f.prefix(1))\(l).\(n2)"
        }
    }

    /// 24 chars from a 63-symbol alphabet (~143 bits), guaranteed to contain each character class.
    static func password(length: Int = 24) -> String {
        let lower = Array("abcdefghijkmnopqrstuvwxyz")
        let upper = Array("ABCDEFGHJKLMNPQRSTUVWXYZ")
        let digits = Array("23456789")
        // Only symbols verified to survive mail.tm's signup -> login round trip.
        // "! ? @ # % ~" are accepted at signup but then rejected at /token (401).
        let symbols = Array("-_=+^*")
        let all = lower + upper + digits + symbols
        var chars = [lower.randomElement()!, upper.randomElement()!, digits.randomElement()!, symbols.randomElement()!]
        while chars.count < length { chars.append(all.randomElement()!) }
        return String(chars.shuffled())
    }
}
