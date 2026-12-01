import Foundation

enum RuleBrowseMode: String, CaseIterable {
    case path = "Path"
    case priority = "Priority"
}

struct RulePathNode: Identifiable, Equatable {
    let id: String
    let title: String
    var ruleID: String?
    var isHost = false
    var children: [RulePathNode] = []

    var ruleCount: Int { ruleID == nil ? children.reduce(0) { $0 + $1.ruleCount } : 1 }
    var groupIDs: [String] { ruleID == nil ? [id] + children.flatMap(\.groupIDs) : [] }

    func ancestors(of ruleID: String) -> [String]? {
        if self.ruleID == ruleID { return [] }
        for child in children {
            if let ancestors = child.ancestors(of: ruleID) { return [id] + ancestors }
        }
        return nil
    }
}

enum RulePathTree {
    private struct Entry {
        let ruleID: String
        let host: String?
        let segments: [String]
        let suffix: String

        init(_ rule: DebugRule) {
            ruleID = rule.id
            let path: String
            if let pattern = rule.urlPattern {
                guard let separator = pattern.range(of: "://") else {
                    host = nil; segments = []; suffix = pattern
                    return
                }
                let remainder = pattern[separator.upperBound...]
                let end = remainder.firstIndex(where: { "/?#".contains($0) }) ?? remainder.endIndex
                guard end > remainder.startIndex else {
                    host = nil; segments = []; suffix = pattern
                    return
                }
                host = String(remainder[..<end]).lowercased()
                path = end == remainder.endIndex ? "/" : String(remainder[end...])
            } else {
                host = rule.host.lowercased()
                path = rule.path
            }
            let end = path.firstIndex(where: { $0 == "?" || $0 == "#" }) ?? path.endIndex
            let pathname = String(path[..<end])
            suffix = String(path[end...])
            segments = (pathname.hasPrefix("/") ? String(pathname.dropFirst()) : pathname)
                .components(separatedBy: "/")
        }
    }

    static func nodes(for rules: [DebugRule]) -> [RulePathNode] {
        let hosts = Dictionary(grouping: rules.map(Entry.init), by: \.host)
        return hosts.keys.sorted {
            ($0 ?? "Other URL patterns").localizedStandardCompare($1 ?? "Other URL patterns") == .orderedAscending
        }.map { host in
            RulePathNode(id: groupID(host: host, prefix: []), title: host ?? "Other URL patterns",
                         isHost: host != nil, children: children(hosts[host] ?? [], at: 0, prefix: []))
        }
    }

    private static func children(_ entries: [Entry], at depth: Int, prefix: [String]) -> [RulePathNode] {
        var result = entries.filter { $0.segments.count == depth }.map {
            leaf($0, title: $0.host == nil ? $0.suffix : "(this path)" + $0.suffix)
        }
        let branches = Dictionary(grouping: entries.filter { $0.segments.count > depth }, by: { $0.segments[depth] })
        for segment in branches.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            guard let branch = branches[segment], let first = branch.first else { continue }
            if branch.count == 1 {
                let relative = first.segments[depth...].joined(separator: "/")
                result.append(leaf(first, title: (relative.isEmpty ? "/" : relative) + first.suffix))
                continue
            }
            var end = depth + 1
            while first.segments.count > end,
                  branch.allSatisfy({ $0.segments.count > end && $0.segments[end] == first.segments[end] }) {
                end += 1
            }
            let components = Array(first.segments[depth..<end])
            let path = prefix + components
            result.append(RulePathNode(id: groupID(host: first.host, prefix: path),
                                       title: "/" + components.joined(separator: "/"),
                                       children: children(branch, at: end, prefix: path)))
        }
        return result
    }

    private static func leaf(_ entry: Entry, title: String) -> RulePathNode {
        RulePathNode(id: "rule:" + entry.ruleID, title: title, ruleID: entry.ruleID)
    }

    private static func groupID(host: String?, prefix: [String]) -> String {
        let parts = [host.map { "host:" + $0 } ?? "patterns:"] + prefix
        return "folder:" + parts.map { "\($0.utf8.count):\($0)" }.joined(separator: "|")
    }
}
