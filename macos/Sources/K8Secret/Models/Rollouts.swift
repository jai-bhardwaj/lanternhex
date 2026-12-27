import Foundation

/// One rollout of a deployment, read from the ReplicaSet Kubernetes keeps for it.
struct Rollout: Identifiable, Hashable, Sendable {
    let revision: Int
    let replicaSet: String
    let createdAt: Date
    /// Rolling back uses an old ReplicaSet again, and only its first use has a date.
    let reused: Bool
    let replicas: Int
    let readyReplicas: Int
    let images: [String]
    /// The pod template, one entry for each thing it says. For comparing.
    let settings: [String: String]
    /// The same template as JSON, to give back to the deployment.
    let template: Data

    var id: Int { revision }
    var rolledOutAt: Date? { reused ? nil : createdAt }

    /// "4.0.1" of "registry.example:5000/shop/checkout:4.0.1", or the first
    /// letters of a digest. Nil without either.
    var tag: String? { images.first.flatMap(Self.tag(of:)) }

    static func tag(of image: String) -> String? {
        if let at = image.firstIndex(of: "@") {
            let digest = image[image.index(after: at)...].split(separator: ":").last.map(String.init) ?? ""
            return tag(of: String(image[..<at])) ?? (digest.isEmpty ? nil : String(digest.prefix(12)))
        }
        // A colon before the last slash belongs to the registry's port.
        let name = image.split(separator: "/").last.map(String.init) ?? image
        guard let colon = name.lastIndex(of: ":") else { return nil }
        let tag = String(name[name.index(after: colon)...])
        return tag.isEmpty ? nil : tag
    }
}

/// One thing a rollout set differently. A nil side was not there.
struct RolloutChange: Identifiable, Hashable, Sendable {
    let what: String
    let from: String?
    let to: String?
    var id: String { what }
}

enum Rollouts {
    static let hidden = "hidden"
    static let restartSetting = "restarted at"

    // MARK: Reading

    /// The rollouts of one deployment, newest first.
    static func parse(_ replicaSets: [[String: Any]], ownedBy deployment: String) -> [Rollout] {
        replicaSets.compactMap { parse($0, ownedBy: deployment) }.sorted { $0.revision > $1.revision }
    }

    private static func parse(_ item: [String: Any], ownedBy deployment: String) -> Rollout? {
        guard let meta = item["metadata"] as? [String: Any],
              let name = meta["name"] as? String,
              (meta["ownerReferences"] as? [[String: Any]])?.contains(where: {
                  $0["kind"] as? String == "Deployment" && $0["name"] as? String == deployment
              }) == true,
              let notes = meta["annotations"] as? [String: Any],
              let revision = (notes["deployment.kubernetes.io/revision"] as? String).flatMap(Int.init),
              let spec = item["spec"] as? [String: Any],
              let template = (spec["template"] as? [String: Any]).map(withoutHash),
              let json = try? JSONSerialization.data(withJSONObject: template, options: [.sortedKeys]) else { return nil }
        let containers = (template["spec"] as? [String: Any])?["containers"] as? [[String: Any]] ?? []
        let formatter = ISO8601DateFormatter()
        return Rollout(
            revision: revision, replicaSet: name,
            createdAt: (meta["creationTimestamp"] as? String).flatMap { formatter.date(from: $0) } ?? Date(),
            reused: notes["deployment.kubernetes.io/revision-history"] != nil,
            replicas: spec["replicas"] as? Int ?? 0,
            readyReplicas: (item["status"] as? [String: Any])?["readyReplicas"] as? Int ?? 0,
            images: containers.compactMap { $0["image"] as? String },
            settings: settings(of: template), template: json)
    }

    /// The ReplicaSet's own label. The deployment must not carry it.
    private static func withoutHash(_ template: [String: Any]) -> [String: Any] {
        var template = template
        guard var meta = template["metadata"] as? [String: Any],
              var labels = meta["labels"] as? [String: Any] else { return template }
        labels.removeValue(forKey: "pod-template-hash")
        meta["labels"] = labels
        template["metadata"] = meta
        return template
    }

    // MARK: Comparing

    /// "3.9.4" and "4.0.1" for two tags of one image, else nil.
    static func tagsOnly(_ from: String?, _ to: String?) -> (from: String, to: String)? {
        func split(_ image: String?) -> (name: Substring, tag: Substring)? {
            guard let image, !image.contains("@"), let colon = image.lastIndex(of: ":"),
                  !image[colon...].contains("/") else { return nil } // a registry's port
            return (image[..<colon], image[image.index(after: colon)...])
        }
        guard let a = split(from), let b = split(to), a.name == b.name else { return nil }
        return (String(a.tag), String(b.tag))
    }

    /// What changed between two templates, the image first.
    static func changes(from old: Rollout, to new: Rollout) -> [RolloutChange] {
        Set(old.settings.keys).union(new.settings.keys)
            .filter { old.settings[$0] != new.settings[$0] }
            .map { key in
                guard isSensitive(key) else { return RolloutChange(what: key, from: old.settings[key], to: new.settings[key]) }
                return RolloutChange(what: key, from: old.settings[key].map { _ in hidden }, to: new.settings[key].map { _ in hidden })
            }
            .sorted { (rank($0.what), $0.what) < (rank($1.what), $1.what) }
    }

    private static func rank(_ what: String) -> Int {
        if what == "image" || what.hasSuffix(" image") { return 0 }
        if what.contains("env ") { return 1 }
        return what == restartSetting ? 3 : 2
    }

    /// A plain environment value can still be a password. Its name says so.
    static func isSensitive(_ setting: String) -> Bool {
        guard let env = setting.range(of: "env ") else { return false }
        let name = setting[env.upperBound...].uppercased()
        return ["PASSWORD", "PASSWD", "SECRET", "TOKEN", "KEY", "CREDENTIAL", "DSN", "_URL", "_URI"].contains { name.contains($0) }
    }

    /// Everything a pod template says, by a name a person would use for it.
    static func settings(of template: [String: Any]) -> [String: String] {
        var out: [String: String] = [:]
        let meta = template["metadata"] as? [String: Any] ?? [:]
        for (key, value) in meta["labels"] as? [String: Any] ?? [:] { out["label \(key)"] = text(value) }
        for (key, value) in meta["annotations"] as? [String: Any] ?? [:] {
            out[key == "kubectl.kubernetes.io/restartedAt" ? restartSetting : "annotation \(key)"] = text(value)
        }
        let spec = template["spec"] as? [String: Any] ?? [:]
        for (key, value) in spec {
            switch key {
            case "containers", "initContainers":
                let containers = value as? [[String: Any]] ?? []
                for (i, container) in containers.enumerated() {
                    let name = container["name"] as? String ?? "\(i + 1)"
                    let prefix = key == "initContainers" ? "init \(name) " : containers.count > 1 ? "\(name) " : ""
                    add(container, prefix, &out)
                }
            default:
                flatten(value, words(key), &out)
            }
        }
        return out
    }

    private static func add(_ container: [String: Any], _ prefix: String, _ out: inout [String: String]) {
        for (key, value) in container {
            switch key {
            case "name": continue
            case "env":
                for entry in value as? [[String: Any]] ?? [] {
                    guard let name = entry["name"] as? String else { continue }
                    out["\(prefix)env \(name)"] = entry["value"] as? String ?? source(entry["valueFrom"]) ?? ""
                }
            case "envFrom":
                for entry in value as? [[String: Any]] ?? [] {
                    for (kind, word) in [("secretRef", "secret"), ("configMapRef", "configmap")] {
                        guard let name = (entry[kind] as? [String: Any])?["name"] as? String else { continue }
                        out["\(prefix)env from \(word) \(name)"] = "all keys"
                    }
                }
            case "resources":
                for (kind, word) in [("requests", "request"), ("limits", "limit")] {
                    for (what, amount) in (value as? [String: Any])?[kind] as? [String: Any] ?? [:] {
                        out["\(prefix)\(what) \(word)"] = text(amount)
                    }
                }
            case "command", "args":
                out[prefix + key] = (value as? [Any])?.map(text).joined(separator: " ") ?? text(value)
            default:
                flatten(value, prefix + words(key), &out)
            }
        }
    }

    private static func source(_ value: Any?) -> String? {
        guard let from = value as? [String: Any] else { return nil }
        for (kind, word) in [("secretKeyRef", "secret"), ("configMapKeyRef", "configmap")] {
            if let ref = from[kind] as? [String: Any], let name = ref["name"] as? String, let key = ref["key"] as? String {
                return "\(key) of \(word) \(name)"
            }
        }
        var parts: [String: String] = [:]
        flatten(from, "", &parts)
        return parts.sorted { $0.key < $1.key }.map(\.value).joined(separator: " ")
    }

    private static func flatten(_ value: Any, _ path: String, _ out: inout [String: String]) {
        func under(_ key: String) -> String { path.isEmpty ? key : "\(path) \(key)" }
        switch value {
        case let map as [String: Any]:
            if map.isEmpty { out[path] = "empty" }
            for (key, inner) in map { flatten(inner, under(words(key)), &out) }
        case let list as [Any]:
            for (i, inner) in list.enumerated() {
                let entry = inner as? [String: Any]
                let name = (entry?["name"] ?? entry?["mountPath"] ?? entry?["containerPort"]).map(text) ?? "\(i + 1)"
                flatten(inner, under(name), &out)
            }
        default:
            out[path] = text(value)
        }
    }

    /// "readinessProbe" is "readiness probe".
    private static func words(_ key: String) -> String {
        guard key.first?.isLowercase == true, !key.contains(where: { $0 == "/" || $0 == "." || $0 == "-" }) else { return key }
        return key.reduce(into: "") { out, c in
            if c.isUppercase { out += " " + c.lowercased() } else { out.append(c) }
        }
    }

    private static func text(_ value: Any) -> String {
        if let string = value as? String { return string }
        // JSON's true and 1 are both NSNumber.
        if let number = value as? NSNumber {
            return String(cString: number.objCType) == "c" ? (number.boolValue ? "true" : "false") : number.stringValue
        }
        return value is NSNull ? "none" : "\(value)"
    }

    // MARK: Words

    /// What to call a rollout: its version when that is new, else its number.
    static func title(of rollout: Rollout, before: Rollout?) -> String {
        if let tag = rollout.tag, tag != before?.tag { return tag }
        return "revision \(rollout.revision)"
    }

    /// One sentence on when it broke. It says "right after" only when the
    /// cluster's own times say so.
    static func headline(_ rollouts: [Rollout], unavailableSince: Date?, now: Date = Date()) -> String {
        guard let current = rollouts.first else { return "The pods keep crashing" }
        let name = title(of: current, before: rollouts.dropFirst().first)
        guard let out = current.rolledOutAt else { return "The pods of \(name) keep crashing" }
        let ago = age(now.timeIntervalSince(out))
        if rollouts.dropFirst().contains(where: { $0.readyReplicas > 0 }), current.readyReplicas == 0 {
            return "\(capital(name)) is not getting ready. It rolled out \(ago) ago"
        }
        guard let since = unavailableSince else { return "The pods of \(name) keep crashing. It rolled out \(ago) ago" }
        let ran = since.timeIntervalSince(out)
        if ran < 600 { return "Broke right after \(name) rolled out, \(ago) ago" }
        return "Broke \(age(now.timeIntervalSince(since))) ago. \(capital(name)) had been running for \(age(ran))"
    }

    private static func capital(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    static func age(_ seconds: TimeInterval) -> String {
        switch max(0, seconds) {
        case ..<60: "\(Int(max(0, seconds)))s"
        case ..<3600: "\(Int(seconds / 60))m"
        case ..<86400: "\(Int(seconds / 3600))h"
        default: "\(Int(seconds / 86400))d"
        }
    }

    // MARK: Going back

    /// kubectl's own way: the whole pod template of the old ReplicaSet.
    static func rollbackPatch(to rollout: Rollout) throws -> Data {
        let template = try JSONSerialization.jsonObject(with: rollout.template)
        return try JSONSerialization.data(withJSONObject: [["op": "replace", "path": "/spec/template", "value": template]])
    }

    /// What goes back, for the question before it happens.
    static func summary(_ changes: [RolloutChange], most: Int = 4) -> String {
        let real = changes.filter { $0.what != restartSetting }
        guard !real.isEmpty else { return "" }
        let named = real.prefix(most).map { c in
            c.from == hidden || c.to == hidden ? c.what : "\(c.what) (\(short(c.from)) to \(short(c.to)))"
        }.joined(separator: ", ")
        return named + (real.count > most ? " and \(real.count - most) more" : "")
    }

    private static func short(_ value: String?) -> String {
        guard let value else { return "not set" }
        if value.isEmpty { return "empty" }
        return value.count <= 40 ? value : "\(value.prefix(18))…\(value.suffix(18))"
    }
}

// MARK: - What reads what

/// The secrets and configmaps a pod template names.
enum References {
    static func id(_ kind: ResourceType, _ name: String) -> String { "\(kind.rawValue)/\(name)" }

    /// `onlyAtStart` leaves out mounted files, which Kubernetes keeps up to
    /// date in a running pod. A mount with a `subPath` it does not.
    static func inTemplate(_ template: [String: Any], onlyAtStart: Bool = false) -> Set<String> {
        var out: Set<String> = []
        var fixedMounts: Set<String> = []
        let spec = template["spec"] as? [String: Any] ?? [:]
        func note(_ kind: ResourceType, _ holder: Any?, _ key: String = "name") {
            if let name = (holder as? [String: Any])?[key] as? String { out.insert(id(kind, name)) }
        }
        for list in ["containers", "initContainers"] {
            for container in spec[list] as? [[String: Any]] ?? [] {
                for entry in container["env"] as? [[String: Any]] ?? [] {
                    let from = entry["valueFrom"] as? [String: Any]
                    note(.secrets, from?["secretKeyRef"])
                    note(.configmaps, from?["configMapKeyRef"])
                }
                for entry in container["envFrom"] as? [[String: Any]] ?? [] {
                    note(.secrets, entry["secretRef"])
                    note(.configmaps, entry["configMapRef"])
                }
                for mount in container["volumeMounts"] as? [[String: Any]] ?? [] where mount["subPath"] != nil || mount["subPathExpr"] != nil {
                    if let volume = mount["name"] as? String { fixedMounts.insert(volume) }
                }
            }
        }
        for volume in spec["volumes"] as? [[String: Any]] ?? [] {
            if onlyAtStart, !fixedMounts.contains(volume["name"] as? String ?? "") { continue }
            note(.secrets, volume["secret"], "secretName")
            note(.configmaps, volume["configMap"])
            for source in (volume["projected"] as? [String: Any])?["sources"] as? [[String: Any]] ?? [] {
                note(.secrets, source["secret"])
                note(.configmaps, source["configMap"])
            }
        }
        if onlyAtStart { return out }
        for pull in spec["imagePullSecrets"] as? [[String: Any]] ?? [] { note(.secrets, pull) }
        return out
    }
}
