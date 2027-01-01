import SwiftUI

/// The rows of a list. In all namespaces they stand under the name of theirs,
/// favourites first, and the arrow keys follow what the eye sees.
struct ResourceRows<Item: Identifiable & Equatable, Row: View>: View where Item.ID == String {
    @Environment(AppState.self) private var state
    let items: [Item]
    @Binding var selection: Item?
    var star: Favourites.Kind? = nil
    let namespace: (Item) -> String
    let name: (Item) -> String
    /// The second value says whether the row must name its namespace.
    @ViewBuilder let row: (Item, Bool) -> Row

    var body: some View {
        let groups = RowGroup.make(items, all: state.allNamespaces, namespace: namespace) { item in
            star.map { state.favourites.contains($0, namespace: namespace(item), name: name(item)) } ?? false
        }
        ScrollViewReader { reader in
        List {
            GroupedRows(groups: groups) { item, showsNamespace in
                Group {
                    if let star {
                        row(item, showsNamespace).favouriteRow(star, namespace: namespace(item), name: name(item))
                    } else {
                        row(item, showsNamespace)
                    }
                }
                .vnextRow(isSelected: selection?.id == item.id, hoverKey: star == nil ? name(item) : nil)
                .onTapGesture { selection = item }
                .background { if item.id == groups.first?.items.first?.id { TracklessScrollBar() } }
                .resourceListRow()
            }
        }
        .id(state.listIdentity(isEmpty: items.isEmpty))
        .vnextKeyboardSelection(items: groups.flatMap(\.items), selection: $selection)
        // Opened from the Overview, ⌘K or with the arrow keys, a row may be
        // out of sight. One that is in sight stays where it is.
        .task(id: "\(selection?.id ?? "")|\(items.isEmpty)") {
            guard let id = selection?.id, !items.isEmpty else { return }
            await Task.yield()
            reader.scrollTo(id)
        }
        }
    }
}

/// The rows of one namespace, or the favourites, in a list of all namespaces.
struct RowGroup<Item: Identifiable>: Identifiable {
    /// Nil where the list needs no headings.
    let title: String?
    let isFavourites: Bool
    let items: [Item]
    var id: String { (isFavourites ? "*" : "") + (title ?? "") }

    /// Favourites come first and keep their namespace on the row; everything
    /// else stands under its namespace, in the order it came.
    static func make(_ items: [Item], all: Bool, namespace: (Item) -> String, favourite: (Item) -> Bool = { _ in false }) -> [RowGroup] {
        guard all else { return items.isEmpty ? [] : [RowGroup(title: nil, isFavourites: false, items: items)] }
        var pinned: [Item] = [], order: [String] = [], bySpace: [String: [Item]] = [:]
        for item in items {
            if favourite(item) { pinned.append(item); continue }
            let space = namespace(item)
            if bySpace[space] == nil { order.append(space) }
            bySpace[space, default: []].append(item)
        }
        return (pinned.isEmpty ? [] : [RowGroup(title: "Favourites", isFavourites: true, items: pinned)])
            + order.sorted().map { RowGroup(title: $0, isFavourites: false, items: bySpace[$0] ?? []) }
    }
}

/// The rows of a list, under their headings.
struct GroupedRows<Item: Identifiable, Row: View>: View {
    let groups: [RowGroup<Item>]
    /// The second value says whether the row must name its namespace.
    @ViewBuilder let row: (Item, Bool) -> Row

    var body: some View {
        ForEach(groups) { group in
            if let title = group.title {
                HStack(spacing: 6) {
                    Text(verbatim: title)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .tip(title)
                    Text(verbatim: "\(group.items.count)")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(Theme.text3)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.text2)
                .padding(.horizontal, ListMetrics.rowPadding)
                .padding(.top, 12)
                .padding(.bottom, 4)
                .resourceListRow()
                .listRowSeparator(.hidden)
                .accessibilityAddTraits(.isHeader)
            }
            ForEach(group.items) { row($0, group.isFavourites) }
        }
    }
}

/// "3 need attention", which leaves only those in the list.
struct AttentionToggle: View {
    let count: Int
    @Binding var isOn: Bool

    var body: some View {
        if count > 0 || isOn {
            HStack(spacing: 6) {
                Button { isOn.toggle() } label: {
                    HStack(spacing: 6) {
                        Circle().fill(count > 0 ? Theme.bad : Theme.ok).frame(width: 7, height: 7)
                        Text(count == 1 ? "1 needs attention" : "\(count) need attention")
                        if isOn { Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold)) }
                    }
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(isOn ? Theme.selRow : Theme.inset, in: Capsule())
                    .overlay(Capsule().strokeBorder(isOn ? Theme.selRing : Theme.line, lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .tip(isOn ? "Show all of them again" : "Show only these")
                Spacer(minLength: 0)
            }
            .listEdges()
            .padding(.bottom, 6)
        }
    }
}
