// Draw: per-element last-writer-wins merge with a hybrid logical clock
//
// What it is: the merge used by nearby collaboration (Multipeer), SharePlay and diverged offline copies.
//
// Why it is interesting: one merge model covers live and offline editing. Content and z-order are separate registers,
// so a concurrent restyle and reorder of the same object both survive, and stamps from a device
// with a clock far in the future are rejected.
//
// Excerpt, trimmed for reading.

import Foundation

/// Curated excerpt: collaboration (nearby Multipeer and SharePlay) and offline edits merge
/// through per-element last-writer-wins registers stamped by a hybrid logical clock.
///
/// * Content and z-order are separate registers, so a concurrent restyle and a reorder of
///   the same object both survive.
/// * Stamps are milliseconds, max(now, last + 1, received), so offline edits order by time
///   and online edits stay causal.
/// * Stamps more than five minutes ahead of this device's clock are rejected, so one device
///   with a wrong clock cannot push every later edit into the future.
/// * Stamps, tombstones and z-indices are persisted in the board file, so two copies edited
///   offline still converge when they meet again.
struct SceneMerge {
    struct Stamp: Codable, Comparable, Hashable {
        var counter: UInt64
        var actor: String
        static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.counter == rhs.counter ? lhs.actor < rhs.actor : lhs.counter < rhs.counter
        }
    }

    struct Record: Codable, Equatable {
        var stamp: Stamp
        var element: Element?      // nil = deleted (tombstone)
        var version: Int
        var z: Double              // fractional z-order index…
        var zStamp: Stamp          // …with its own stamp
    }

    static let maxClockSkew: UInt64 = 5 * 60 * 1000

    private(set) var records: [String: Record] = [:]
    let actor: String
    private var clock: UInt64 = 0

    private mutating func tick() -> Stamp {
        let now = UInt64(max(0, Date().timeIntervalSince1970 * 1000))
        clock = max(clock &+ 1, now)
        return Stamp(counter: clock, actor: actor)
    }

    /// Applies a peer's records; returns the ids whose merged value changed.
    mutating func receive(_ incomingRecords: [String: Record], now: Date = Date()) -> Set<String> {
        let limit = UInt64(max(0, now.timeIntervalSince1970 * 1000)) + Self.maxClockSkew
        var changed: Set<String> = []
        for (id, incoming) in incomingRecords {
            guard incoming.stamp.counter <= limit, incoming.zStamp.counter <= limit else { continue }
            clock = max(clock, incoming.stamp.counter, incoming.zStamp.counter)
            guard var merged = records[id] else {
                records[id] = incoming; changed.insert(id); continue
            }
            let current = merged
            if Self.wins(incoming, over: current) {
                merged.stamp = incoming.stamp; merged.element = incoming.element; merged.version = incoming.version
            }
            if current.zStamp < incoming.zStamp || (current.zStamp == incoming.zStamp && current.z < incoming.z) {
                merged.z = incoming.z; merged.zStamp = incoming.zStamp
            }
            if merged != current { records[id] = merged; changed.insert(id) }
        }
        return changed
    }
}
