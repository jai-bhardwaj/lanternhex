import SwiftUI

/// The kubectl command for what is on screen, one click from the clipboard.
struct KubectlLine: View {
    @Environment(AppState.self) private var state
    let command: String
    @State private var copied = false

    var body: some View {
        Button {
            SecretPasteboard.copyPlain(command)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.6))
                copied = false
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "terminal")
                    .font(.system(size: 10.5))
                Text(verbatim: command)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11, weight: .semibold))
                    .fixedSize()
            }
            .foregroundStyle(copied ? Theme.ok : Theme.text2)
            .padding(.horizontal, DetailMetrics.edge)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(Theme.inset)
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
        .tip(command)
        .accessibilityLabel("Copy the kubectl command: \(command)")
    }
}

/// A command in the middle of a page, for when kubectl is the next step.
struct CommandBox: View {
    let command: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 10) {
            Text(verbatim: command)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(copied ? "Copied" : "Copy") {
                SecretPasteboard.copyPlain(command)
                copied = true
            }
            .buttonStyle(Theme.SoftPill())
            .fixedSize()
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
    }
}

extension View {
    /// The command stands under the whole pane, whatever tab is open.
    func kubectlLine(_ kind: ResourceType, _ namespace: String, _ name: String, _ view: Kubectl.View = .overview) -> some View {
        modifier(WithKubectlLine(kind: kind, namespace: namespace, name: name, view: view))
    }

    /// Turns to the tab that ⌘K or a letter asked for: the YAML, or the first.
    func tabOnRequest(_ kind: ResourceType, _ id: String?, open: @escaping (_ yaml: Bool) -> Void) -> some View {
        modifier(TabOnRequest(kind: kind, id: id, open: open))
    }
}

private struct WithKubectlLine: ViewModifier {
    @Environment(AppState.self) private var state
    let kind: ResourceType, namespace: String, name: String, view: Kubectl.View

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            KubectlLine(command: Kubectl.command(kind, namespace, name, context: state.context, view: view))
        }
    }
}

private struct TabOnRequest: ViewModifier {
    @Environment(AppState.self) private var state
    let kind: ResourceType, id: String?, open: (Bool) -> Void

    func body(content: Content) -> some View {
        content.onChange(of: state.wantsTab, initial: true) { _, wanted in
            guard let wanted, let id, wanted.thing == "\(kind.rawValue)/\(id)" else { return }
            state.wantsTab = nil
            open(wanted.yaml)
        }
    }
}
