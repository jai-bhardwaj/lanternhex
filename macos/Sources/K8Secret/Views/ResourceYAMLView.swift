import SwiftUI

/// The YAML tab, as the prototype has on every detail pane: the live manifest
/// straight from the API server, not a rendering of what the app parsed.
///
/// Secrets are the exception the app exists for — their values stay redacted
/// here, because base64 is not encryption and a manifest view is not a request
/// to reveal anything.
struct ResourceYAMLView: View {
    @Environment(AppState.self) private var state
    let type: ResourceType
    let namespace: String
    let name: String
    /// When set, the tab offers Edit, which opens the YAML editor. This keeps
    /// one YAML place per resource: read here, edit from here.
    var onEdit: (() -> Void)? = nil

    @State private var yaml = ""
    @State private var failure: String?
    @State private var loading = true
    @State private var copied = false

    private var path: String {
        AppState.apiPath(for: type, namespace: namespace, name: name)
    }

    /// Said beside the button, where it is read before the click. The editor has
    /// to show the values: its text is what gets written back.
    static func editNote(for type: ResourceType, canEdit: Bool) -> String? {
        type == .secrets && canEdit ? "Edit shows all values until you close the editor." : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if type == .secrets {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Values redacted", systemImage: "eye.slash")
                        if let note = Self.editNote(for: type, canEdit: onEdit != nil) {
                            Text(note).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text3)
                }
                Spacer()
                if let onEdit {
                    Button(action: onEdit) {
                        Label("Edit", systemImage: "pencil")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .buttonStyle(Theme.SoftPill())
                    .tip("Edit this resource's YAML")
                }
                Button {
                    SecretPasteboard.copyPlain(yaml)
                    withAnimation(Motion.stateChange) { copied = true }
                    Task {
                        try? await Task.sleep(for: .seconds(1.6))
                        withAnimation(Motion.stateChange) { copied = false }
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .buttonStyle(Theme.SoftPill())
                .disabled(yaml.isEmpty)
            }
            .padding(.horizontal, DetailMetrics.edge)
            .padding(.top, 12)
            .padding(.bottom, 8)

            if loading {
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 40)
            } else if let failure {
                Text(failure)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.bad)
                    .padding(.horizontal, DetailMetrics.edge)
            } else {
                // A two-axis scroll view centres content smaller than itself,
                // so a short manifest floated in the middle of the pane. The
                // content is held to at least the viewport, anchored top-left.
                GeometryReader { viewport in
                ScrollView([.vertical, .horizontal]) {
                    Text(YAMLHighlighter.attributed(yaml))
                        .font(.system(size: 13, design: .monospaced))
                        .lineSpacing(3.4)                 // the prototype's 1.7 line-height
                        .textSelection(.enabled)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .frame(minWidth: viewport.size.width, minHeight: viewport.size.height,
                               alignment: .topLeading)
                        .tracklessScrollBar()
                }
                }
                // The box stands still between the pane's edges, and long lines
                // scroll inside it.
                .background(Theme.inset)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line, lineWidth: 1))
                .rowPart("yaml box")
                .padding(.horizontal, DetailMetrics.edge)
                .padding(.bottom, 16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: path) { await load() }
    }

    private func load() async {
        loading = true
        failure = nil
        do {
            yaml = try await state.manifestYAML(path: path, redactingData: type == .secrets)
        } catch {
            failure = error.localizedDescription
        }
        loading = false
    }
}


/// The prototype's YAML colouring: keys in the cluster accent, quoted strings
/// in the warning hue, comments muted.
///
/// Deliberately lexical rather than a real parse. This renders a manifest the
/// server sent, so it is already valid YAML — the job here is to make structure
/// scannable, and a tokeniser that never fails is worth more than one that is
/// exactly right about edge cases nobody will look at.
enum YAMLHighlighter {
    static func attributed(_ yaml: String) -> AttributedString {
        var out = AttributedString()
        for (index, line) in yaml.components(separatedBy: "\n").enumerated() {
            if index > 0 { out += AttributedString("\n") }
            out += highlight(line)
        }
        return out
    }

    private static func highlight(_ line: String) -> AttributedString {
        let trimmed = line.trimmingCharacters(in: .whitespaces)

        if trimmed.hasPrefix("#") {
            var comment = AttributedString(line)
            comment.foregroundColor = Theme.text3
            return comment
        }

        // `key:` — everything up to the first colon that isn't inside a value.
        // A leading "- " is a sequence marker and belongs with the indent.
        guard let colon = line.firstIndex(of: ":") else {
            var plain = AttributedString(line)
            plain.foregroundColor = Theme.text2
            return plain
        }

        let keyPart = String(line[line.startIndex...colon])
        let rest = String(line[line.index(after: colon)...])

        var key = AttributedString(keyPart)
        key.foregroundColor = Theme.cpu

        var value = AttributedString(rest)
        // Quoted scalars read as data; everything else is ordinary text.
        value.foregroundColor = rest.contains("\"") ? Theme.warn : Theme.text2

        return key + value
    }
}
