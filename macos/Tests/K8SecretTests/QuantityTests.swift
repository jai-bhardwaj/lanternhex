import XCTest
@testable import K8Secret

/// Every way Kubernetes may write an amount of CPU or memory.
final class QuantityTests: XCTestCase {
    func testMemoryInEveryUnit() {
        let ki = 1024
        for (text, expected) in [
            ("8Ki", 8), ("8Mi", 8 * ki), ("8Gi", 8 * ki * ki), ("8Ti", 8 * ki * ki * ki),
            ("8Pi", 8 * ki * ki * ki * ki), ("8Ei", 8 * ki * ki * ki * ki * ki),
            ("1024", 1), ("1073741824", ki * ki), ("0", 0),
            // Units of 1000, in bytes, rounded down to KiB.
            ("1k", 0), ("128k", 125), ("128M", 125_000), ("128G", 125_000_000),
            ("128T", 125_000_000_000), ("128P", 125_000_000_000_000), ("1E", 976_562_500_000_000),
            ("1e9", 976_562), ("1E9", 976_562), ("1e+9", 976_562), ("1.024e3", 1), ("1024000m", 1),
            ("1.5Gi", 1_572_864), ("0.5Ti", 536_870_912), (".5Mi", 512), ("+2Ki", 2),
        ] { XCTAssertEqual(Quantity.kibibytes(text), expected, text) }
    }

    func testCPUInEveryUnit() {
        for (text, expected) in [
            ("250m", 250), ("1", 1000), ("0.5", 500), ("0.1", 100), ("0.29", 290), ("1.001", 1001), ("2.5", 2500),
            ("212345678n", 212), ("999999n", 0), ("1500u", 1), ("1k", 1_000_000), ("1e3", 1_000_000), ("1e-3", 1), ("64", 64_000),
        ] { XCTAssertEqual(Quantity.millicores(text), expected, text) }
    }

    func testWhatIsNotAnAmountCountsAsNothing() {
        for text in ["", "Mi", "abc", "1.2.3", "1-2", "8ti", "8KI", "8 Gi", "1e", "1e99", "1ex", "--1", ".", "NaN", "inf", "٣Gi"] {
            XCTAssertNil(Quantity.parse(text), text)
            XCTAssertEqual(Quantity.kibibytes(text), 0, text)
        }
        XCTAssertEqual(Quantity.kibibytes("-5Gi"), 0)
    }

    func testVeryLargeAmountsDoNotOverflow() {
        for text in ["999999999Ei", "9e30", "99999999999999999999999999999999999E"] {
            let one = Quantity.kibibytes(text)
            XCTAssertGreaterThan(one, 0, text)
            XCTAssertGreaterThan((0..<50).reduce(0) { sum, _ in sum + one }, one, text)
        }
        XCTAssertEqual(Quantity.percent(.max, of: 1), 1_000_000)
        XCTAssertEqual(Quantity.percent(.max, of: .max), 100)
        XCTAssertNil(Quantity.percent(5, of: 0))
        for whole in 1...300 { for part in 0...whole { XCTAssertEqual(Quantity.percent(part, of: whole), part * 100 / whole) } }
    }

    private func pod(cpuRequest: String, cpuLimit: String, memRequest: String, memLimit: String) -> K8sPod {
        K8sPod(id: "n/p", name: "p", namespace: "n", phase: "Running", readyCount: 1, totalCount: 1, restarts: 0, nodeName: "", podIP: "",
               hostIP: "", createdAt: Date(), labels: [:],
               containers: [ContainerInfo(name: "c", image: "i", ready: true, restarts: 0, state: "running", stateReason: "",
                                          cpuRequest: cpuRequest, cpuLimit: cpuLimit, memRequest: memRequest, memLimit: memLimit)],
               ownerKind: "", ownerName: "")
    }

    func testTheSharesOfRequestAndLimitReadTheSameUnits() {
        let use = PodMetrics(name: "p", containers: [.init(name: "c", cpu: "250000000n", memory: "2Ti")], namespace: "n")
        XCTAssertEqual(use.totalMemory, "2.0Ti")
        let big = pod(cpuRequest: "0.5", cpuLimit: "1", memRequest: "4Ti", memLimit: "8Ti")
        XCTAssertEqual(use.memPercent(pod: big), 50)
        XCTAssertEqual(use.memLimitPercent(pod: big), 25)
        XCTAssertEqual(use.cpuPercent(pod: big), 50)
        XCTAssertEqual(use.cpuLimitPercent(pod: big), 25)
        let powers = pod(cpuRequest: "5e-1", cpuLimit: "1000m", memRequest: "2199023255552", memLimit: "1e13")
        XCTAssertEqual(use.memPercent(pod: powers), 100)
        XCTAssertEqual(use.memLimitPercent(pod: powers), 21)
        XCTAssertEqual(use.cpuPercent(pod: powers), 50)
    }

    func testVeryLargeUsesAreStillShort() {
        XCTAssertEqual(PodMetrics.memoryText(Quantity.kibibytes("8Ti")), "8.0Ti")
        XCTAssertEqual(PodMetrics.memoryText(Quantity.kibibytes("1200Ti")), "1.2Pi")
        XCTAssertEqual(PodMetrics.memoryText(Quantity.kibibytes("8Ei")), "8.0Ei")
    }
}
