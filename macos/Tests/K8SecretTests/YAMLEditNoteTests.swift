import AppKit
import SwiftUI
import XCTest
@testable import K8Secret

/// The YAML tab of a secret hides the values; its Edit button does not. The tab
/// says so where it is read before the click.
@MainActor
final class YAMLEditNoteTests: FakeClusterTestCase {

    func testOnlySecretsWithAnEditButtonSayIt() {
        XCTAssertEqual(ResourceYAMLView.editNote(for: .secrets, canEdit: true), "Edit shows all values until you close the editor.")
        XCTAssertNil(ResourceYAMLView.editNote(for: .secrets, canEdit: false))
        for type in ResourceType.allCases where type != .secrets {
            XCTAssertNil(ResourceYAMLView.editNote(for: type, canEdit: true), type.rawValue)
        }
    }

    /// The words must be true: all values, also after the lock, and until the
    /// editor is closed.
    func testEditShowsAllValuesUntilTheEditorIsClosed() async throws {
        let values = ["one": "Zmlyc3Q=", "two": "c2Vjb25k"]
        let cluster = try fake { method, path in
            path.hasSuffix("/secrets/s")
                ? .json(200, ["apiVersion": "v1", "kind": "Secret", "type": "Opaque", "data": values,
                              "metadata": ["name": "s", "namespace": "shop", "resourceVersion": "1"]])
                : FakeCluster.openCluster(method, path)
        }
        try useContexts([("lab", cluster.server, "shop")])
        let state = AppState()
        await state.connect()
        await state.selectSecret(K8sSecret(id: "shop/s", name: "s", namespace: "shop", type: "Opaque", createdAt: Date()))
        state.selectedSecret = K8sSecret(id: "shop/s", name: "s", namespace: "shop", type: "Opaque", createdAt: Date())
        let path = AppState.apiPath(for: .secrets, namespace: "shop", name: "s")

        let tab = try await state.manifestYAML(path: path, redactingData: true)
        for value in values.values { XCTAssertFalse(tab.contains(value), "the tab itself hides them") }

        try XCTSkipIf(NSScreen.main == nil, "no window server")
        state.showYAMLEditor = true
        let host = NSHostingView(rootView: YAMLEditorView().environment(state).frame(width: 720, height: 540))
        host.frame = NSRect(x: 0, y: 0, width: 720, height: 540)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        addTeardownBlock { @MainActor in window.close() }
        func text(_ view: NSView) -> String? {
            (view as? NSTextView)?.string ?? view.subviews.lazy.compactMap(text).first
        }
        try await eventually("the editor's text") { values.values.allSatisfy { (text(host) ?? "").contains($0) } }
        state.lockSecrets()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(values.values.allSatisfy { (text(host) ?? "").contains($0) }, "the lock does not close the editor")
        XCTAssertTrue(state.showYAMLEditor)
        state.requestCloseYAMLEditor()
        XCTAssertFalse(state.showYAMLEditor)
        state.stopMetricsPolling()
        state.stopDestinationPolling()
    }
}
