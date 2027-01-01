import SwiftUI

/// Every key of the window on one card. Opened with "?".
struct ShortcutsPanel: View {
    @Environment(AppState.self) private var state

    private static let everywhere: [(String, String)] = [
        ("⌘K", "Jump to anything, and do anything with it"), (".", "Actions for what is open"), ("⌘[  ⌘]", "Back and forward"),
        ("⌘1 to ⌘9", "The screens in the sidebar"), ("/", "Filter the list"), ("↑  ↓", "Move through the list"),
        ("⌘R", "Read it again"), ("⌃⌘K", "Switch cluster"), ("?", "Show this"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Keyboard shortcuts")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Spacer()
                Button { state.shortcutsOpen = false } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Close")
            }
            FitOrScroll {
                BesideOrBelow(least: 520, share: 0.5, gap: 32) {
                    section("Anywhere", Self.everywhere)
                    section("With something open", LetterShortcut.letters.map { (String($0.key).uppercased(), $0.does) })
                }
            }
        }
        .padding(20)
        .frame(maxWidth: 660)
        .popGlass(radius: 18)
    }

    private func section(_ title: String, _ keys: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.text2)
            ForEach(keys, id: \.0) { key, does in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    KeyCap(key).frame(width: 84, alignment: .leading)
                    Text(does)
                        .font(.system(size: 13.5))
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct KeyCap: View {
    let key: String
    init(_ key: String) { self.key = key }

    var body: some View {
        Text(verbatim: key)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.text2)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Theme.lineStrong, lineWidth: 1))
    }
}

/// The cluster stopped answering: what is on screen stays, and says how old it is.
struct LostConnectionBar: View {
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "bolt.horizontal.circle").font(.system(size: 15)).foregroundStyle(Theme.warn)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(verbatim: "\(state.context) stopped answering. "
                     + (state.lastUpdated.map { "This was read \(formatAge($0)) ago, and nothing can be changed until it answers." }
                        ?? "Nothing can be changed until it answers."))
                    .font(.system(size: 13.5))
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(state.tryNow ? "Trying…" : "Try now") { state.tryNow = true }
                .buttonStyle(Theme.SoftPill())
                .disabled(state.tryNow)
                .fixedSize()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(Theme.badge(Theme.warn))
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
        .accessibilityElement(children: .contain)
    }
}
