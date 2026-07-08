import Foundation

/// Deterministic, gentle fallback names for agents that have no default name.
///
/// The same sessionId always yields the same name (stable across refreshes and launches),
/// using a fixed FNV-1a hash so it never depends on Swift's per-run seeded hasher.
enum NameGenerator {
    private static let adjectives = [
        "Mellow", "Curious", "Cozy", "Quiet", "Sunny", "Drowsy", "Gentle", "Plucky",
        "Nimble", "Cheerful", "Wistful", "Bumbling", "Snug", "Merry", "Tidy", "Breezy",
        "Dapper", "Fuzzy", "Sleepy", "Rosy", "Amber", "Velvet", "Clever", "Humble"
    ]
    private static let creatures = [
        "Marmot", "Otter", "Wren", "Pebble", "Sprout", "Ferret", "Puffin", "Dormouse",
        "Hedgehog", "Cricket", "Quokka", "Newt", "Finch", "Moth", "Tadpole", "Bunny",
        "Sparrow", "Acorn", "Mushroom", "Beetle", "Snail", "Cloudlet", "Ember", "Pip"
    ]

    static func name(for sessionId: String) -> String {
        let h = fnv1a(sessionId)
        let adj = adjectives[Int(h % UInt64(adjectives.count))]
        let noun = creatures[Int((h / 97) % UInt64(creatures.count))]
        return "\(adj) \(noun)"
    }

    private static func fnv1a(_ s: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in s.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }
}
