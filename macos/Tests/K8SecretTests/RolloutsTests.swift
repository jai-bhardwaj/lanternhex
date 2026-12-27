import XCTest
@testable import K8Secret

final class RolloutsTests: XCTestCase {
    private func replicaSet(_ revision: Int, image: String, env: [[String: Any]] = [], ready: Int = 0, created: String = "2026-01-01T00:00:00Z",
                            owner: String = "checkout", reused: Bool = false, limit: String = "256Mi", restarted: String? = nil) -> [String: Any] {
        var notes = ["deployment.kubernetes.io/revision": "\(revision)"]
        if reused { notes["deployment.kubernetes.io/revision-history"] = "1" }
        var meta: [String: Any] = ["labels": ["app": "checkout", "pod-template-hash": "h\(revision)"]]
        if let restarted { meta["annotations"] = ["kubectl.kubernetes.io/restartedAt": restarted] }
        return [
            "metadata": ["name": "checkout-h\(revision)", "namespace": "shop", "creationTimestamp": created, "annotations": notes,
                         "ownerReferences": [["kind": "Deployment", "name": owner]]] as [String: Any],
            "spec": ["replicas": 2, "template": ["metadata": meta, "spec": [
                "serviceAccountName": "shop",
                "containers": [["name": "app", "image": image, "env": env, "resources": ["limits": ["memory": limit]],
                                "readinessProbe": ["httpGet": ["path": "/ready", "port": 8080]]] as [String: Any]],
            ] as [String: Any]] as [String: Any]] as [String: Any],
            "status": ["readyReplicas": ready],
        ]
    }

    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    func testRolloutsAreTheDeploymentsOwnNewestFirst() {
        let all = Rollouts.parse([replicaSet(9, image: "a:1"), replicaSet(10, image: "a:2"), replicaSet(3, image: "b:1", owner: "checkout-api")],
                                 ownedBy: "checkout")
        XCTAssertEqual(all.map(\.revision), [10, 9])
        XCTAssertEqual(all.first?.tag, "2")
    }

    func testADiffNamesWhatAPersonChanged() {
        let all = Rollouts.parse([
            replicaSet(2, image: "shop/checkout:4.0.1", env: [["name": "CACHE", "value": "redis"], ["name": "API_TOKEN", "value": "two"],
                                                             ["name": "USER", "valueFrom": ["secretKeyRef": ["name": "db", "key": "user"]]]], limit: "128Mi"),
            replicaSet(1, image: "shop/checkout:4.0.0", env: [["name": "API_TOKEN", "value": "one"]]),
        ], ownedBy: "checkout")
        let changes = Rollouts.changes(from: all[1], to: all[0])
        XCTAssertEqual(changes, [
            RolloutChange(what: "image", from: "shop/checkout:4.0.0", to: "shop/checkout:4.0.1"),
            RolloutChange(what: "env API_TOKEN", from: "hidden", to: "hidden"),
            RolloutChange(what: "env CACHE", from: nil, to: "redis"),
            RolloutChange(what: "env USER", from: nil, to: "user of secret db"),
            RolloutChange(what: "memory limit", from: "256Mi", to: "128Mi"),
        ])
        XCTAssertFalse("\(changes)".contains("two"), "a token in plain text is not shown")
        XCTAssertEqual(all[0].settings["readiness probe http get path"], "/ready")
        let back = Rollouts.summary(Rollouts.changes(from: all[0], to: all[1]))
        XCTAssertTrue(back.hasPrefix("image (shop/checkout:4.0.1 to shop/checkout:4.0.0), env API_TOKEN, "), back)
        XCTAssertTrue(back.hasSuffix(" and 1 more"), back)
    }

    func testARestartIsNoChangeOfSettings() {
        let all = Rollouts.parse([replicaSet(2, image: "a:1", restarted: "2026-01-02T00:00:00Z"), replicaSet(1, image: "a:1")], ownedBy: "checkout")
        XCTAssertEqual(Rollouts.changes(from: all[1], to: all[0]).map(\.what), [Rollouts.restartSetting])
        XCTAssertEqual(Rollouts.summary(Rollouts.changes(from: all[1], to: all[0])), "")
        XCTAssertEqual(Rollouts.title(of: all[0], before: all[1]), "revision 2", "the version is the same, so it names nothing")
    }

    func testRollingBackGivesTheWholeOldTemplateWithoutItsHash() throws {
        let old = try XCTUnwrap(Rollouts.parse([replicaSet(1, image: "a:1")], ownedBy: "checkout").first)
        let patch = try XCTUnwrap(JSONSerialization.jsonObject(with: Rollouts.rollbackPatch(to: old)) as? [[String: Any]])
        XCTAssertEqual(patch.count, 1)
        XCTAssertEqual(patch[0]["op"] as? String, "replace")
        XCTAssertEqual(patch[0]["path"] as? String, "/spec/template")
        let template = try XCTUnwrap(patch[0]["value"] as? [String: Any])
        XCTAssertEqual((template["metadata"] as? [String: Any])?["labels"] as? [String: String], ["app": "checkout"])
        XCTAssertEqual((template["spec"] as? [String: Any])?["serviceAccountName"] as? String, "shop")
    }

    func testRightAfterIsSaidOnlyWhenTheTimesSaySo() {
        let now = date("2026-01-10T00:26:00Z")
        func say(_ sets: [[String: Any]], since: String?) -> String {
            Rollouts.headline(Rollouts.parse(sets, ownedBy: "checkout"), unavailableSince: since.map(date), now: now)
        }
        let old = replicaSet(1, image: "a:4.0.0")
        let new = replicaSet(2, image: "a:4.0.1", created: "2026-01-10T00:00:00Z")
        XCTAssertEqual(say([new, old], since: "2026-01-10T00:01:00Z"), "Broke right after 4.0.1 rolled out, 26m ago")
        XCTAssertEqual(say([new, replicaSet(1, image: "a:4.0.0", ready: 2)], since: nil), "4.0.1 is not getting ready. It rolled out 26m ago")
        XCTAssertEqual(say([old], since: "2026-01-09T23:26:00Z"), "Broke 1h ago. 4.0.0 had been running for 8d")
        XCTAssertEqual(say([replicaSet(3, image: "a:4.0.0", reused: true), new], since: "2026-01-10T00:01:00Z"),
                       "The pods of 4.0.0 keep crashing", "an old ReplicaSet does not say when it was used again")
        XCTAssertEqual(say([], since: nil), "The pods keep crashing")
    }

    func testTheTagOfAnImage() {
        XCTAssertEqual(Rollout.tag(of: "registry.example:5000/shop/checkout:4.0.1"), "4.0.1")
        XCTAssertNil(Rollout.tag(of: "registry.example:5000/shop/checkout"), "a port is no version")
        XCTAssertEqual(Rollout.tag(of: "a:1.2@sha256:0123456789abcdef"), "1.2")
        XCTAssertEqual(Rollout.tag(of: "a@sha256:0123456789abcdef"), "0123456789ab")
    }

    func testATemplateNamesTheSecretsAndConfigMapsItReads() {
        let template: [String: Any] = ["spec": [
            "imagePullSecrets": [["name": "pull"]],
            "initContainers": [["name": "i", "envFrom": [["configMapRef": ["name": "init"]]]] as [String: Any]],
            "containers": [["name": "c", "envFrom": [["secretRef": ["name": "all"]]],
                            "volumeMounts": [["name": "w", "mountPath": "/f", "subPath": "f"], ["name": "v", "mountPath": "/t"]],
                            "env": [["name": "A", "valueFrom": ["secretKeyRef": ["name": "db", "key": "k"]]], ["name": "B", "value": "x"]]] as [String: Any]],
            "volumes": [["name": "v", "secret": ["secretName": "tls"]], ["name": "w", "configMap": ["name": "files"]],
                        ["name": "p", "projected": ["sources": [["secret": ["name": "token"]]]]]] as [[String: Any]],
        ] as [String: Any]]
        XCTAssertEqual(References.inTemplate(template), Set(["pull", "all", "db", "tls", "token"].map { References.id(.secrets, $0) }
            + ["init", "files"].map { References.id(.configmaps, $0) }))
        XCTAssertEqual(References.inTemplate(template, onlyAtStart: true), Set(["all", "db"].map { References.id(.secrets, $0) }
            + ["init", "files"].map { References.id(.configmaps, $0) }), "mounted files change by themselves, but not under a subPath")
        XCTAssertEqual(References.inTemplate([:]), [])
    }

    func testTheCommandIsSafeToPasteAndNeverPrintsASecret() {
        XCTAssertEqual(Kubectl.command(.pods, "shop", "web-1", context: "staging", view: .logs),
                       "kubectl --context staging -n shop logs web-1 --all-containers --tail=200")
        XCTAssertEqual(Kubectl.command(.secrets, "shop", "db", context: "staging", view: .yaml), "kubectl --context staging -n shop describe secret db")
        XCTAssertEqual(Kubectl.quoted("a b; rm 'x'"), #"'a b; rm '\''x'\'''"#)
        XCTAssertEqual(Kubectl.quoted("$(id)"), "'$(id)'")
        XCTAssertEqual(Kubectl.canList(.secrets, context: "a", namespace: nil), "kubectl --context a auth can-i list secrets -A")
    }

    func testTheSameImageShowsOnlyItsTags() {
        let same = Rollouts.tagsOnly("host:5000/shop/web:3.9.4", "host:5000/shop/web:4.0.1")
        XCTAssertEqual(same?.from, "3.9.4")
        XCTAssertEqual(same?.to, "4.0.1")
        XCTAssertNil(Rollouts.tagsOnly("shop/web:1", "shop/api:1"))
        XCTAssertNil(Rollouts.tagsOnly("host:5000/web", "host:5000/web:2"), "a port is not a tag")
        XCTAssertNil(Rollouts.tagsOnly("web@sha256:aa", "web@sha256:bb"))
        XCTAssertNil(Rollouts.tagsOnly(nil, "web:1"))
    }
}
