import Foundation

/// Finds rules that send links to the same place and can be folded into one "any of" rule
/// without changing where any link goes.
enum RuleMerger {
    /// A set of rules that can be merged into the first one (`ids[0]`), in list order.
    struct Group: Hashable, Sendable {
        var ids: [UUID]
        var target: Target?
        /// Stable identity used to remember a dismissed suggestion.
        var key: String { ids.map(\.uuidString).sorted().joined(separator: ",") }
    }

    static func suggestions(_ rules: [Rule]) -> [Group] {
        var used = Set<UUID>()
        var groups: [Group] = []
        for (i, anchor) in rules.enumerated() where !used.contains(anchor.id) && isMergeable(anchor) {
            var ids = [anchor.id]
            for j in rules.indices where j > i {
                let r = rules[j]
                guard !used.contains(r.id), isMergeable(r), r.target == anchor.target else { continue }
                // Moving `r` up to the anchor's slot is safe only if no rule in between that sends
                // links elsewhere could also match what `r` matches.
                let between = rules[(i + 1)..<j].filter { $0.enabled && $0.target != anchor.target }
                guard between.allSatisfy({ disjoint($0, r) }) else { continue }
                ids.append(r.id)
            }
            if ids.count > 1 {
                used.formUnion(ids)
                groups.append(Group(ids: ids, target: anchor.target))
            }
        }
        return groups
    }

    /// Folds the group into its first rule (kept in place, as "match any"); the others are removed.
    static func merge(_ rules: [Rule], _ group: Group) -> [Rule] {
        guard let anchorIndex = rules.firstIndex(where: { $0.id == group.ids.first }) else { return rules }
        let members = Set(group.ids)
        var merged = rules[anchorIndex]
        // Clear auto-generated single-site names (like those from ⌘-pick) so the merged
        // rule shows "site + N more" instead of only the first site's domain.
        let anchorName = merged.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let firstValue = merged.conditions.first?.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !anchorName.isEmpty, anchorName == firstValue {
            merged.name = ""
        }
        var seen = Set<String>()
        merged.conditions = group.ids
            .compactMap { id in rules.first { $0.id == id } }
            .flatMap(\.conditions)
            .filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .filter { seen.insert(conditionKey($0)).inserted }
        merged.matchAll = false
        return rules.compactMap { r in
            if r.id == merged.id { return merged }
            return members.contains(r.id) ? nil : r
        }
    }

    /// Undoes a merge: one rule per condition, same target, in place.
    static func split(_ rules: [Rule], _ id: UUID) -> [Rule] {
        guard let i = rules.firstIndex(where: { $0.id == id }) else { return rules }
        let rule = rules[i]
        guard canSplit(rule) else { return rules }
        let parts = rule.conditions.enumerated().map { n, c in
            var r = rule
            if n > 0 { r.id = UUID() }
            r.name = ""
            r.matchAll = true
            r.conditions = [c]
            return r
        }
        var out = rules
        out.replaceSubrange(i...i, with: parts)
        return out
    }

    static func canSplit(_ r: Rule) -> Bool { !r.matchAll && r.conditions.count > 1 }

    // MARK: - Internals

    private static func effective(_ r: Rule) -> [Condition] {
        r.conditions.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// An enabled rule whose conditions are alternatives ("any", or just one condition).
    private static func isMergeable(_ r: Rule) -> Bool {
        let c = effective(r)
        return r.enabled && !c.isEmpty && (!r.matchAll || c.count == 1)
    }

    private static func conditionKey(_ c: Condition) -> String {
        "\(c.field.rawValue)|\(c.op.rawValue)|\(c.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    /// What a condition pins down, when it's simple enough to reason about.
    private enum Constraint {
        case host(String, subdomains: Bool)
        case source(String)
    }

    private static func constraint(_ c: Condition) -> Constraint? {
        switch (c.field, c.op) {
        case (_, .isDomain), (_, .isUnder):
            let d = RuleEngine.parseSite(c.value).domain
            return d.isEmpty ? nil : .host(d, subdomains: true)
        case (.host, .equals):
            let d = RuleEngine.normalizeDomain(c.value)
            return d.isEmpty ? nil : .host(d, subdomains: false)
        case (.sourceApp, .equals):
            return .source(c.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        default:
            return nil
        }
    }

    /// True only when no link can satisfy both conditions. Unknown → false (not provably disjoint).
    private static func disjoint(_ a: Condition, _ b: Condition) -> Bool {
        switch (constraint(a), constraint(b)) {
        case let (.host(x, sx), .host(y, sy)):
            let overlap = x == y || (sx && y.hasSuffix("." + x)) || (sy && x.hasSuffix("." + y))
            return !overlap
        case let (.source(x), .source(y)):
            return x != y
        default:
            return false
        }
    }

    /// True only when no link can match both rules. `moved` is mergeable, so it matches
    /// when any of its conditions does.
    private static func disjoint(_ other: Rule, _ moved: Rule) -> Bool {
        let oc = effective(other)
        guard !oc.isEmpty else { return true } // never matches
        return effective(moved).allSatisfy { m in
            other.matchAll ? oc.contains { disjoint($0, m) } : oc.allSatisfy { disjoint($0, m) }
        }
    }
}
