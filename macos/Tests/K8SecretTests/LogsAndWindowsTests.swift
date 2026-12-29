import XCTest
@testable import K8Secret

/// A closed window kept reading logs: SwiftUI keeps its views and their tasks.
@MainActor
final class LogsAndWindowsTests: FakeClusterTestCase {
    private var cluster: FakeCluster!

    private func begin() throws {
        cluster = try fake { method, path in
            path.hasSuffix("/log") ? .json(200, ["line": "one"]) : FakeCluster.openCluster(method, path)
        }
        try useContexts([("a", cluster.server, "shop")])
    }

    private var reads: Int { cluster.paths.filter { $0.hasSuffix("/log") }.count }

    private func following() async throws -> (AppState, Task<Void, Never>) {
        try begin()
        let state = AppState(initialContext: "a")
        state.followPause = .milliseconds(50)
        state.watchTimes = .init(tick: .milliseconds(20), quiet: .milliseconds(300), probe: 0.4, secondLook: .milliseconds(50),
                                 firstPause: .milliseconds(100), lastPause: .milliseconds(300))
        state.windowShown()
        await state.connect()
        state.selectedPod = K8sClient.parsePodStatic(["metadata": ["name": "web-1", "namespace": "shop"]])
        let task = Task { await state.followPodLogs(container: nil, tailLines: 200, sinceSeconds: nil) }
        try await eventually("two reads") { self.reads >= 2 }
        return (state, task)
    }

    func testFollowEndsWithItsWindowAndGoesOnWhenShownAgain() async throws {
        let (state, task) = try await following()
        state.windowClosed()
        try await Task.sleep(for: .milliseconds(200))
        let before = cluster.requests.count
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(cluster.requests.count, before, "nobody looks at it")
        XCTAssertTrue(state.podLogs.contains("one"), "the lines stay: \(state.podLogs)")

        let read = reads
        state.windowShown()
        try await eventually("Follow goes on") { self.reads >= read + 2 }
        task.cancel()
        state.windowClosed()
    }

    func testAReadThatHangsEndsWithTheWindow() async throws {
        let (state, task) = try await following()
        cluster.freeze()
        let read = reads
        try await eventually("a read that hangs") { self.reads > read }
        state.windowClosed()
        try await eventually("it ends", within: 2) { !state.loadingLogs }
        XCTAssertTrue(state.podLogs.contains("one"), state.podLogs)
        task.cancel()
    }

    func testFollowWaitsWhileTheClusterIsOffAndSendsNoLogin() async throws {
        let (state, task) = try await following()
        cluster.freeze()    // takes requests, so that they can be counted
        try await eventually("not reachable", within: 15) { state.clusterUnreachable }
        try await eventually("the read that waited ends") { !state.loadingLogs }
        let read = reads, logins = cluster.requests.filter { $0.authorization != nil }.count
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(state.clusterUnreachable)
        XCTAssertEqual(reads, read)
        XCTAssertEqual(cluster.requests.filter { $0.authorization != nil }.count, logins)
        XCTAssertTrue(state.podLogs.contains("one"), "the lines stay: \(state.podLogs)")

        cluster.thaw()
        try await eventually("back", within: 10) { !state.clusterUnreachable }
        let again = reads
        try await eventually("Follow goes on") { self.reads >= again + 2 }
        task.cancel()
        state.windowClosed()
    }

    // MARK: - Live Tail

    private func tail() throws -> LogStreamState {
        try begin()
        return LogStreamState(id: LogStreamID(context: "a", namespace: "shop", pod: "web-1", container: ""))
    }

    func testLiveTailEndsWithItsWindowAndGoesOnWhenShownAgain() async throws {
        let logs = try tail()
        logs.windowShown()
        logs.windowShown()      // SwiftUI says it more than once
        try await eventually("a stream") { self.cluster.openLogStreams == 1 && logs.lines.count == 1 }
        logs.windowClosed()
        logs.windowClosed()
        try await eventually("no stream") { self.cluster.openLogStreams == 0 }
        let before = cluster.requests.count
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(cluster.requests.count, before)

        logs.windowShown()
        try await eventually("the stream again") { self.cluster.openLogStreams == 1 && logs.lines.count == 1 }
        logs.windowClosed()
        try await eventually("no stream") { self.cluster.openLogStreams == 0 }
    }

    func testAPausedLiveTailStaysPaused() async throws {
        let logs = try tail()
        logs.windowShown()
        try await eventually("a stream") { self.cluster.openLogStreams == 1 }
        logs.stop()
        logs.windowClosed()
        let before = cluster.requests.count
        logs.windowShown()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(cluster.requests.count, before)
        XCTAssertFalse(logs.isStreaming)
    }

    func testPauseKeepsTheStreamAndResumeReadsNothingTwice() async throws {
        let logs = try tail()
        logs.windowShown()
        try await eventually("a stream") { self.cluster.openLogStreams == 1 && logs.lines.count == 1 }
        logs.pause()
        logs.resume()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(logs.lines.count, 1)

        logs.pause()
        logs.windowClosed()     // nobody looks: the stream ends
        try await eventually("no stream") { self.cluster.openLogStreams == 0 }
        logs.windowShown()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(reads, 1, "paused stays paused")
        await logs.readAgain()
        try await eventually("read again") { self.cluster.openLogStreams == 1 && logs.lines.count == 1 && !logs.isPaused }
        logs.windowClosed()
    }

    func testLiveTailClosedWhileItConnectsOpensNoStream() async throws {
        let logs = try tail()
        cluster.freeze()
        logs.windowShown()
        try await eventually("it connects") { !self.cluster.requests.isEmpty }
        logs.windowClosed()
        cluster.thaw()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(reads, 0)
        XCTAssertFalse(logs.isStreaming)
        XCTAssertNil(logs.error)
    }
}
