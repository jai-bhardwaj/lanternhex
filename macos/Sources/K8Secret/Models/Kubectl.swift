import Foundation

/// The kubectl command for what is on screen, to paste into a terminal.
enum Kubectl {
    enum View { case overview, logs, events, history, yaml }

    static func command(_ kind: ResourceType, _ namespace: String, _ name: String, context: String,
                        view: View = .overview) -> String {
        let place = "kubectl --context \(quoted(context)) -n \(quoted(namespace))"
        let word: String = switch kind {
        case .deployments: "deployment"
        case .pods: "pod"
        case .cronjobs: "cronjob"
        case .services: "service"
        case .ingresses: "ingress"
        case .secrets: "secret"
        case .configmaps: "configmap"
        }
        let name = quoted(name)
        // `get -o yaml` would print a secret's values into the terminal.
        if kind == .secrets { return "\(place) describe secret \(name)" }
        switch view {
        case .overview: return "\(place) get \(word) \(name)" + (kind == .pods || kind == .deployments ? " -o wide" : "")
        case .logs: return "\(place) logs \(kind == .pods ? name : "\(word)/\(name)") --all-containers --tail=200"
        case .events: return "\(place) events --for \(word)/\(name)"
        case .history: return "\(place) rollout history \(word)/\(name)"
        case .yaml: return "\(place) get \(word) \(name) -o yaml"
        }
    }

    /// Asks the cluster whether this login may list something.
    static func canList(_ kind: ResourceType, context: String, namespace: String?) -> String {
        "kubectl --context \(quoted(context)) auth can-i list \(kind.rawValue.lowercased())"
            + (namespace.map { " -n \(quoted($0))" } ?? " -A")
    }

    static func quoted(_ word: String) -> String {
        let plain = word.unicodeScalars.allSatisfy {
            $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "-_./:@%+=,".unicodeScalars.contains($0))
        }
        return plain && !word.isEmpty ? word : "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
