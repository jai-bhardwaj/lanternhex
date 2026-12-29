import Foundation

/// An invented shop with one thing of everything: a crash after a rollout, a
/// very long name, a stopped deployment, secrets and what reads them.
enum DemoShop {
    static let longName = "checkout-payment-reconciliation-worker-europe-north-canary-blue"

    private static func ago(_ minutes: Double) -> String {
        ISO8601DateFormatter().string(from: Date(timeIntervalSinceNow: -minutes * 60))
    }

    private struct App {
        let name: String, space: String
        var replicas = 2, ready = 2, tag = "2.8.1"
    }

    private static let apps = [
        App(name: "checkout", space: "shop", replicas: 3, ready: 0, tag: "4.0.1"), App(name: "storefront", space: "shop", replicas: 4, ready: 4),
        App(name: "catalog", space: "shop"), App(name: "search", space: "shop", replicas: 3, ready: 3),
        App(name: "payments-api", space: "payments", replicas: 3, ready: 3), App(name: "ledger", space: "payments"),
        App(name: longName, space: "payments", replicas: 1, ready: 1), App(name: "mailer", space: "notifications", replicas: 2, ready: 1),
        App(name: "old-importer", space: "notifications", replicas: 0, ready: 0), App(name: "coredns", space: "kube-system"),
    ]

    private static func template(_ app: App, tag: String, hash: String?) -> [String: Any] {
        var labels = ["app": app.name]
        if let hash { labels["pod-template-hash"] = hash }
        var env: [[String: Any]] = [["name": "LOG_LEVEL", "value": tag == "4.0.1" ? "debug" : "info"]]
        if tag == "4.0.1" { env.append(["name": "PAYMENTS_URL", "value": "http://payments-api.payments:8080"]) }
        return ["metadata": ["labels": labels],
                "spec": ["containers": [["name": "app", "image": "registry.example/\(app.space)/\(app.name):\(tag)", "env": env,
                                         "envFrom": [["secretRef": ["name": "\(app.name)-credentials"]], ["configMapRef": ["name": "\(app.space)-settings"]]],
                                         "resources": ["requests": ["cpu": "100m", "memory": "128Mi"], "limits": ["memory": tag == "4.0.1" ? "128Mi" : "256Mi"]]]]]]
    }

    private static func deployment(_ app: App) -> [String: Any] {
        let down = app.ready < app.replicas
        return ["metadata": ["name": app.name, "namespace": app.space, "creationTimestamp": ago(60 * 24 * 90), "generation": 3, "labels": ["app": app.name],
                             "annotations": ["deployment.kubernetes.io/revision": "12"]],
                "spec": ["replicas": app.replicas, "selector": ["matchLabels": ["app": app.name]], "strategy": ["type": "RollingUpdate"],
                         "template": template(app, tag: app.tag, hash: nil)],
                "status": ["observedGeneration": 3, "replicas": app.replicas, "readyReplicas": app.ready, "availableReplicas": app.ready, "updatedReplicas": app.replicas,
                           "conditions": [["type": "Available", "status": down ? "False" : "True", "reason": down ? "MinimumReplicasUnavailable" : "MinimumReplicasAvailable",
                                           "message": "", "lastTransitionTime": ago(25)],
                                          ["type": "Progressing", "status": "True", "reason": app.name == "mailer" ? "ReplicaSetUpdated" : "NewReplicaSetAvailable",
                                           "message": "", "lastTransitionTime": ago(25)]]]]
    }

    private static func replicaSet(_ app: App, revision: Int, tag: String, minutes: Double, live: Bool) -> [String: Any] {
        ["metadata": ["name": "\(app.name)-\(revision)f9c", "namespace": app.space, "creationTimestamp": ago(minutes),
                      "annotations": ["deployment.kubernetes.io/revision": "\(revision)"], "ownerReferences": [["kind": "Deployment", "name": app.name]]],
         "spec": ["replicas": live ? app.replicas : 0, "template": template(app, tag: tag, hash: "\(revision)f9c")],
         "status": ["replicas": live ? app.replicas : 0, "readyReplicas": live ? app.ready : 0]]
    }

    private static func pods(_ app: App) -> [[String: Any]] {
        (0..<app.replicas).map { i in
            let ready = i < app.ready, crash = app.name == "checkout"
            let state: [String: Any] = ready ? ["running": ["startedAt": ago(600)]] : ["waiting": ["reason": crash ? "CrashLoopBackOff" : "ContainerCreating"]]
            var status: [String: Any] = ["name": "app", "ready": ready, "restartCount": crash ? 7 + i : 0, "state": state, "image": "x"]
            if crash { status["lastState"] = ["terminated": ["exitCode": 1, "reason": "Error"]] }
            return ["metadata": ["name": "\(app.name)-12f9c-\(["x2k9p", "b7mwq", "t4hzd", "n8rvc"][i % 4])", "namespace": app.space,
                                 "creationTimestamp": ago(crash ? 26 : 60 * 30), "labels": ["app": app.name],
                                 "ownerReferences": [["kind": "ReplicaSet", "name": "\(app.name)-12f9c"]]],
                    "spec": ["nodeName": "node-\(i % 3)", "containers": [["name": "app", "image": "registry.example/\(app.space)/\(app.name):\(app.tag)"]]],
                    "status": ["phase": ready || crash ? "Running" : "Pending", "podIP": "10.0.0.\(i + 4)", "hostIP": "192.168.0.\(i + 2)", "containerStatuses": [status]]]
        }
    }

    private static func holder(_ name: String, _ space: String, _ keys: [String: String], secret: Bool) -> [String: Any] {
        var out: [String: Any] = ["metadata": ["name": name, "namespace": space, "creationTimestamp": ago(60 * 24 * 40), "resourceVersion": "4711"],
                                  "data": secret ? keys.mapValues { Data($0.utf8).base64EncodedString() } : keys]
        if secret { out["type"] = "Opaque" }
        return out
    }

    private static let secretKeys = ["DATABASE_URL": "postgres://checkout:not-a-real-password@db.shop:5432/checkout", "SESSION_KEY": "made-up-9f2c", "EMPTY": "",
                                     "TLS_CHAIN": String(repeating: "MIIBszCCAVmgAwIBAgIUZ", count: 40)]

    static func answer(_ method: String, _ path: String) -> FakeCluster.Reply {
        let parts = path.split(separator: "/").map(String.init)
        let space = parts.firstIndex(of: "namespaces").flatMap { $0 + 1 < parts.count ? parts[$0 + 1] : nil }
        func list(_ items: [[String: Any]]) -> FakeCluster.Reply {
            .json(200, FakeCluster.list(items.filter { item in space == nil || (item["metadata"] as? [String: Any])?["namespace"] as? String == space }))
        }
        if path == "/api/v1/namespaces" { return .json(200, FakeCluster.namespaces("kube-system", "notifications", "payments", "shop")) }
        if path.hasSuffix("/log") {
            return .text("2026-01-01T10:00:01Z listening on :8080\n2026-01-01T10:00:02Z Error: connect ECONNREFUSED payments-api.payments:8080\n")
        }
        if path.contains("metrics.k8s.io") {
            guard path.hasSuffix("/pods") else { return .json(200, FakeCluster.list([["metadata": ["name": "node-0"], "usage": ["cpu": "1400m", "memory": "5Gi"]]])) }
            return list(apps.flatMap { app in
                pods(app).enumerated().filter { $0.offset < app.ready }.map { i, pod in
                    ["metadata": pod["metadata"] as Any, "containers": [["name": "app", "usage": ["cpu": "\(app.name.count * 17 + i * 9)m", "memory": "\(90 + app.name.count * 8)Mi"]]]]
                }
            })
        }
        switch parts.last {
        case "nodes": return .json(200, FakeCluster.list([["metadata": ["name": "node-0"], "status": ["capacity": ["cpu": "4", "memory": "16Gi"], "allocatable": ["cpu": "4", "memory": "16Gi"]]]]))
        case "deployments": return list(apps.map(deployment))
        case "replicasets":
            return list(apps.prefix(1).flatMap { app in
                [replicaSet(app, revision: 12, tag: "4.0.1", minutes: 26, live: true), replicaSet(app, revision: 11, tag: "3.9.4", minutes: 60 * 52, live: false),
                 replicaSet(app, revision: 10, tag: "3.9.3", minutes: 60 * 24 * 9, live: false)]
            })
        case "pods": return list(apps.flatMap(pods))
        case "secrets": return list(apps.map { holder("\($0.name)-credentials", $0.space, secretKeys, secret: true) })
        case "configmaps": return list(["shop", "payments", "notifications"].map { holder("\($0)-settings", $0, ["LOG_LEVEL": "info", "REGION": "north"], secret: false) })
        case "services":
            return list(apps.map { app in
                ["metadata": ["name": app.name, "namespace": app.space, "creationTimestamp": ago(60 * 24 * 90)],
                 "spec": ["type": "ClusterIP", "clusterIP": "10.96.0.12", "selector": ["app": app.name], "ports": [["port": 8080, "protocol": "TCP", "targetPort": 8080]]]]
            })
        case "cronjobs":
            let jobs: [(String, String, String, Bool, Double)] = [("nightly-report", "shop", "0 2 * * *", false, 600), ("ledger-close", "payments", "*/15 * * * *", false, 9),
                                                                  ("old-cleanup", "notifications", "0 0 * * 0", true, 17280)]
            return list(jobs.map { name, space, schedule, suspended, minutes -> [String: Any] in
                ["metadata": ["name": name, "namespace": space, "creationTimestamp": ago(60 * 24 * 60)],
                 "spec": ["schedule": schedule, "suspend": suspended, "concurrencyPolicy": "Forbid",
                          "jobTemplate": ["spec": ["template": ["spec": ["containers": [["name": "app", "image": "registry.example/\(space)/\(name):1.4.0"]]]]]]],
                 "status": ["lastScheduleTime": ago(minutes), "lastSuccessfulTime": ago(minutes - 1)]]
            })
        case "ingresses":
            let hosts: [(String, String, String, Bool)] = [("storefront", "shop", "shop.example", true), ("catalog", "shop", "catalog.shop.example", true),
                                                           ("payments-api", "payments", "pay.example", false)]
            return list(hosts.map { name, space, host, tls -> [String: Any] in
                let backend: [String: Any] = ["service": ["name": name, "port": ["number": 8080]]]
                let path: [String: Any] = ["path": "/", "pathType": "Prefix", "backend": backend]
                var spec: [String: Any] = ["ingressClassName": "nginx", "rules": [["host": host, "http": ["paths": [path]]]]]
                if tls { spec["tls"] = [["hosts": [host], "secretName": "\(name)-tls"]] }
                return ["metadata": ["name": name, "namespace": space, "creationTimestamp": ago(60 * 24 * 60)], "spec": spec]
            })
        case "events":
            return list([("checkout", "shop", "BackOff", "Warning", "Back-off restarting failed container app in pod checkout-12f9c-x2k9p", 3.0),
                         ("mailer", "notifications", "FailedScheduling", "Warning", "0/3 nodes are available: 3 Insufficient memory.", 6),
                         ("storefront", "shop", "ScalingReplicaSet", "Normal", "Scaled up replica set storefront-12f9c to 4", 22)].map { name, space, reason, type, message, minutes in
                ["metadata": ["name": name, "namespace": space, "uid": name], "type": type, "reason": reason, "message": message, "count": 4,
                 "lastTimestamp": ago(minutes), "involvedObject": ["name": name, "namespace": space, "kind": "Deployment"]]
            })
        default: break
        }
        if parts.count > 2, let name = parts.last {
            switch parts[parts.count - 2] {
            case "secrets": return .json(200, holder(name, space ?? "", secretKeys, secret: true))
            case "configmaps": return .json(200, holder(name, space ?? "", ["LOG_LEVEL": "info", "REGION": "north"], secret: false))
            case "deployments":
                if let app = apps.first(where: { $0.name == name && $0.space == space }) { return .json(200, deployment(app)) }
            case "pods":
                if let pod = apps.flatMap(pods).first(where: { ($0["metadata"] as? [String: Any])?["name"] as? String == name }) { return .json(200, pod) }
            default: break
            }
        }
        return FakeCluster.openCluster(method, path)
    }
}
