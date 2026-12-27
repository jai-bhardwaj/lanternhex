import XCTest
@testable import K8Secret

/// ⌘K without a window: which rows a chain of steps and words finds.
final class ChainTests: XCTestCase {
    private typealias Thing = Chain.Thing

    private static let checkout = Thing(
        kind: .deployments, namespace: "shop", name: "checkout", state: .broken, note: "2 pods crash-looping", replicas: 2,
        related: [Thing.id(.pods, "shop", "checkout-7d9f-abcde"), Thing.id(.secrets, "shop", "checkout-db")])
    private static let things = [
        checkout,
        Thing(kind: .pods, namespace: "shop", name: "checkout-7d9f-abcde", state: .broken),
        Thing(kind: .secrets, namespace: "shop", name: "checkout-db", keys: ["db_password", "db_user"]),
        Thing(kind: .deployments, namespace: "shop", name: "search", replicas: 3),
        Thing(kind: .services, namespace: "shop", name: "search", port: 8080),
        Thing(kind: .deployments, namespace: "bank", name: "search", replicas: 1),
        Thing(kind: .cronjobs, namespace: "bank", name: "nightly"),
        Thing(kind: .cronjobs, namespace: "bank", name: "weekly", suspended: true),
    ]
    private let index = ChainIndex(
        cluster: "staging-eu", clusters: [.init(name: "staging-eu"), .init(name: "prod-eu", production: true)],
        namespaces: ["shop", "bank"], things: things)

    private func rows(_ query: String, _ links: [Chain.Link] = []) -> [Chain.Option] { index.options(links: links, query: query) }
    private func first(_ query: String, _ links: [Chain.Link] = []) -> Chain.Move? { rows(query, links).first?.move }

    func testTypedWordsReachAnActionOfAResource() {
        XCTAssertEqual(first("shop checkout logs"), .act(.liveTail, Self.checkout))
        XCTAssertEqual(first("logs checkout shop"), .act(.liveTail, Self.checkout), "in any order")
        XCTAssertEqual(first("bank search restart"), .act(.restart, Self.things[5]))
        XCTAssertEqual(first("copy db_password"), .act(.copyKey("db_password"), Self.things[2]))
        XCTAssertEqual(first("shop/checkout › history"), .act(.history, Self.checkout), "as it is written elsewhere")
    }

    func testEveryWordHasToFit() {
        for option in rows("bank search") {
            guard case .act(_, let thing) = option.move else { continue }
            XCTAssertEqual(thing.namespace, "bank", option.id)
        }
        XCTAssertTrue(rows("shop checkout nonsense").isEmpty)
    }

    func testATypoIsForgivenOnlyWhenNothingFitsAsWritten() {
        XCTAssertEqual(first("chekcout"), .act(.open, Self.checkout))
        XCTAssertEqual(first("seach restart"), .act(.restart, Self.things[3]))
        XCTAssertEqual(Chain.fit("shop", "shot"), 0)
        XCTAssertEqual(Chain.fit("shop", "shot", loose: true), 0.5)
        XCTAssertEqual(Chain.fit("web", "wed", loose: true), 0, "three letters are too few to guess from")
    }

    func testAWholeNameBeatsAStartAndAStartBeatsAnInside() {
        XCTAssertGreaterThan(Chain.fit("web", "web"), Chain.fit("web", "web-api"))
        XCTAssertGreaterThan(Chain.fit("web", "web-api"), Chain.fit("web", "my-web"))
        XCTAssertGreaterThan(Chain.fit("web", "my-web"), Chain.fit("web", "cobweb"))
        XCTAssertEqual(Chain.fit("api", "capi-api"), 3, "the later place is a start")
        XCTAssertEqual(Chain.fit("eb", "web"), 0, "two letters inside a word say nothing")
    }

    func testScopesChainToo() {
        XCTAssertEqual(first("shop secrets"), .go(cluster: nil, namespace: "shop", kind: .secrets))
        XCTAssertEqual(first("svc"), .go(cluster: nil, namespace: nil, kind: .services), "kubectl's short names")
        XCTAssertEqual(rows("shop secrets").first?.links, [.namespace("shop"), .kind(.secrets)])
        let inBank = rows("", [.namespace("bank"), .kind(.cronjobs)])
        XCTAssertEqual(inBank.first?.move, .go(cluster: nil, namespace: "bank", kind: .cronjobs))
        XCTAssertEqual(inBank.dropFirst().map(\.trail), [["nightly"], ["weekly"]])
    }

    func testAnotherClusterIsNamedBeforeItIsAsked() {
        XCTAssertEqual(first("prod"), .go(cluster: "prod-eu", namespace: nil, kind: nil))
        XCTAssertEqual(first("prod-eu pods"), .go(cluster: "prod-eu", namespace: nil, kind: .pods))
        XCTAssertEqual(first("prod-eu search restart"), .search(cluster: "prod-eu", words: "search restart"))
        XCTAssertFalse(rows("search").contains { if case .search = $0.move { true } else { false } })
        XCTAssertEqual(first("search", [.cluster("prod-eu"), .kind(.pods)]), .search(cluster: "prod-eu", words: "po search"))
    }

    func testAResourceOffersWhatItsKindCanDoAndWhatBelongsToIt() {
        let steps: [Chain.Link] = [.thing(Self.checkout)]
        XCTAssertEqual(rows("", steps).map(\.group).filter { $0 == "Connected to it" }.count, 2)
        XCTAssertEqual(first("", steps), .act(.open, Self.checkout))
        XCTAssertEqual(first("undo", steps), .act(.rollBack, Self.checkout), "other words for it")
        XCTAssertEqual(first("db", steps), .act(.open, Self.things[2]))
        func titles(_ thing: Thing) -> [String] { Chain.actions(for: thing).map(\.title) }
        XCTAssertTrue(titles(Self.things[6]).contains("Run now"))
        XCTAssertFalse(titles(Self.things[7]).contains("Run now"), "a suspended cron job is resumed first")
        XCTAssertFalse(titles(Thing(kind: .services, namespace: "a", name: "b")).contains("Port forward"), "no port to forward")
    }

    func testAScaleTakesANumberFromNoneToFiveHundred() {
        let steps: [Chain.Link] = [.thing(Self.checkout), .scale(Self.checkout)]
        XCTAssertEqual(rows("7", steps).map(\.move), [.scale(Self.checkout, to: 7)])
        XCTAssertEqual(rows("0", steps).map(\.move), [.scale(Self.checkout, to: 0)])
        for refused in ["2", "501", "-1", "7a", "99999999999999999999"] { XCTAssertTrue(rows(refused, steps).isEmpty, refused) }
        XCTAssertFalse(rows("", steps).contains { $0.move == .scale(Self.checkout, to: 2) }, "what it has already")
    }

    func testNothingTypedShowsWhatIsBrokenFirst() {
        XCTAssertEqual(rows("").prefix(2).map(\.group), ["Needs attention", "Needs attention"])
        XCTAssertTrue(rows("").contains { $0.cluster == "prod-eu" })
    }

    func testEveryRowHasItsOwnIdAndALargeClusterItsLimit() {
        let many = ChainIndex(cluster: "a", clusters: [], namespaces: ["ns"], things: (0..<5000).map {
            Thing(kind: .pods, namespace: "ns", name: "worker-\($0)")
        })
        XCTAssertEqual(many.options(links: [], query: "worker").count, Chain.most)
        XCTAssertEqual(many.options(links: [], query: "worker-4321").first?.trail, ["worker-4321"])
        for query in ["", "shop", "search", "prod-eu", "checkout logs"] {
            let ids = rows(query).map(\.id)
            XCTAssertEqual(Set(ids).count, ids.count, query)
        }
    }
}
