import AppKit
import SwiftUI

/// Every measure of the seven resource lists, in one place.
enum ListMetrics {
    /// The first column: the dot on Pods, the star in the other lists.
    static let lead: CGFloat = 18
    /// Names, and everything under them, start here, from the list's left side.
    static let textStart: CGFloat = edge + lead
    /// Title, filter field, dot, age and separators keep this far from both sides.
    static let edge: CGFloat = 18
    /// The least a list gets beside a detail pane.
    static let narrowest: CGFloat = 364
    /// The list itself keeps 8 of `edge` free on both sides; the row adds the rest.
    static let rowPadding: CGFloat = 10
    static let columnGap: CGFloat = 6
    static let ageWidth: CGFloat = 39
    /// A namespace beside the columns needs this much; with less it gets a line.
    static let namespaceBeside: CGFloat = 120

    // The columns of line 2, each at the same place in every row. The narrowest
    // list has 310 for them, so all of them fit at every width.
    static let status: CGFloat = 78
    static let ready: CGFloat = 48
    /// Deployments run to four digits on both sides, "1000/1200".
    static let replicas: CGFloat = 70
    static let restarts: CGFloat = 46
    static let cpu: CGFloat = 50
    static let memory: CGFloat = 61
    static let schedule: CGFloat = 146
    static let lastRun: CGFloat = 70
    static let serviceType: CGFloat = 84
    static let clusterIP: CGFloat = 107
    static let ports: CGFloat = 105
    static let keys: CGFloat = 78

    static let pods = total(status, ready, restarts, cpu, memory)
    static let deployments = total(status, replicas, cpu, memory)
    static let cronJobs = total(status, schedule, lastRun)
    static let services = total(serviceType, clusterIP, ports)
    /// The host takes what is left over; this is the least it is given.
    static let ingresses = pods

    static func total(_ columns: CGFloat...) -> CGFloat {
        columns.reduce(0, +) + columnGap * CGFloat(columns.count - 1)
    }

    /// The width of the list beside a detail pane.
    @MainActor static func listWidth(window: CGFloat, sidebar: CGFloat) -> CGFloat {
        min(520, max(narrowest, (window - sidebar) * 0.4)).rounded() + scroller
    }

    /// Scroll bars that are always shown (a mouse, or the setting "Always")
    /// need this much beside what scrolls; the others need nothing.
    @MainActor static var scroller: CGFloat { ScrollBarWidth.shared.now }

    /// Whether the namespace ends line 2. Asked with the list's width, never
    /// the row's content, so all rows of a list are equally high.
    static func namespaceFitsBeside(columns: CGFloat, rowsWidth: CGFloat) -> Bool {
        rowsWidth - textStart - edge - columns - columnGap >= namespaceBeside
    }
}

/// Follows the Mac: the kind of scroll bar changes when a mouse is plugged in.
@MainActor @Observable
final class ScrollBarWidth {
    static let shared = ScrollBarWidth()
    private(set) var now = ScrollBarWidth.read()

    private static func read() -> CGFloat {
        NSScroller.preferredScrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }

    private init() {
        NotificationCenter.default.addObserver(forName: NSScroller.preferredScrollerStyleDidChangeNotification,
                                               object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ScrollBarWidth.shared.now = ScrollBarWidth.read() }
        }
    }
}

private struct ListRowsWidthKey: EnvironmentKey { static let defaultValue: CGFloat = ListMetrics.narrowest }
extension EnvironmentValues {
    /// The width the list has for its rows, without the scroll bar.
    var listRowsWidth: CGFloat {
        get { self[ListRowsWidthKey.self] }
        set { self[ListRowsWidthKey.self] = newValue }
    }
}

/// The one row of all resource lists. Line 1: the name and the age. Line 2:
/// columns of fixed width. The namespace ends line 2 in a wide list and has a
/// line of its own in a narrow one. Nothing wraps and nothing drops out; only
/// the namespace and the name are shortened, in the middle.
struct ListRow<Columns: View>: View {
    let name: String
    let age: String
    /// Set only while all namespaces are shown.
    var namespace: String? = nil
    var dot: Color? = nil
    let columnsWidth: CGFloat
    /// For columns so narrow that they stand beside the name.
    var oneLine = false
    /// The whole row in words, for VoiceOver.
    let spoken: String
    @ViewBuilder var columns: Columns
    @Environment(\.listRowsWidth) private var rowsWidth

    var body: some View {
        if oneLine {
            nameAndColumns
        } else {
            twoLines
        }
    }

    private var nameText: some View {
        Text(verbatim: name)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.text)
            .lineLimit(1)
            .truncationMode(.middle)
            .rowPart("name")
            .tip(name)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var ageText: some View {
        Text(verbatim: age)
            .font(.system(size: 12))
            .monospacedDigit()
            .foregroundStyle(Theme.text3)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .rowPart("age")
            .frame(width: ListMetrics.ageWidth, alignment: .trailing)
    }

    private var nameAndColumns: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                nameText
                columns
                ageText
            }
            .frame(height: 18)
            if let namespace { namespaceText(namespace).frame(height: 15) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    @ViewBuilder
    private var twoLines: some View {
        let beside = ListMetrics.namespaceFitsBeside(columns: columnsWidth, rowsWidth: rowsWidth)
        HStack(alignment: .top, spacing: 0) {
            if let dot {
                Circle().fill(dot)
                    .frame(width: 8, height: 8)
                    .rowPart("dot")
                    .padding(.top, 5)
                    .frame(width: ListMetrics.lead, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    nameText
                    ageText
                }
                .frame(height: 18)
                HStack(spacing: ListMetrics.columnGap) {
                    HStack(spacing: ListMetrics.columnGap) { columns }
                        .frame(minWidth: columnsWidth, maxWidth: beside && namespace != nil ? columnsWidth : .infinity,
                               alignment: .leading)
                    if let namespace, beside {
                        namespaceText(namespace)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .frame(height: 17)
                if let namespace, !beside {
                    namespaceText(namespace).frame(height: 15)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private func namespaceText(_ namespace: String) -> some View {
        Text(verbatim: namespace)
            .font(.system(size: 12))
            .foregroundStyle(Theme.text2)
            .lineLimit(1)
            .truncationMode(.middle)
            .rowPart("namespace")
            .tip(namespace)
    }
}

/// The status word: plain while all is well, on its soft background when not,
/// so that a list shows what needs a look. Its column never grows: a word that
/// is too long is cut at the end and shown whole on hover.
struct RowStatus: View {
    let text: String
    let color: Color
    var isWell = false

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: isWell ? 12 : 11.5, weight: isWell ? .regular : .semibold))
            .lineLimit(1)
            // "Suspended" is half a point wider than the column.
            .minimumScaleFactor(0.93)
            .foregroundStyle(isWell ? Theme.text2 : color)
            .padding(.horizontal, isWell ? 0 : 7)
            .padding(.vertical, 1.5)
            .background(isWell ? .clear : Theme.badge(color), in: Capsule())
            .rowPart("status")
            // "Succeeded", "Suspended" and "CrashLoop" are the longest that fit.
            .tip(text.count > 9 ? text : "")
            .frame(width: ListMetrics.status, alignment: .leading)
    }
}

/// A number, with or without its icon. An empty text leaves the column empty.
struct RowNumber: View {
    let part: String
    let text: String
    var icon: String? = nil
    let color: Color
    let width: CGFloat
    var hint = ""

    var body: some View {
        HStack(spacing: 3) {
            if !text.isEmpty {
                if let icon { Image(systemName: icon).font(.system(size: 10)) }
                Text(verbatim: text)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    // PodMetrics keeps numbers short enough for their column.
                    // If one is longer after all it is set smaller, for a cut
                    // number is a wrong number.
                    .minimumScaleFactor(0.7)
            }
        }
        .foregroundStyle(color)
        .rowPart(text.isEmpty ? nil : part)
        .tip(text.isEmpty ? "" : hint)
        .frame(width: width, alignment: .leading)
    }
}

/// Words in a column: cut when they are too long, and then whole on hover.
struct RowText: View {
    let part: String
    let text: String
    var mono = false
    var cut: Text.TruncationMode = .tail
    /// nil takes what is left over.
    let width: CGFloat?
    /// From this many letters on the text may not fit, and hovering shows it.
    var mayCutFrom = 0
    var hint: String? = nil

    var body: some View {
        let shown = Text(verbatim: text)
            .font(.system(size: mono ? 11.5 : 12, weight: mono ? .medium : .regular, design: mono ? .monospaced : .default))
            .foregroundStyle(Theme.text2)
            .lineLimit(1)
            .truncationMode(cut)
            .rowPart(text.isEmpty ? nil : part)
            .tip(hint ?? (text.count >= mayCutFrom ? text : ""))
        if let width {
            shown.frame(width: width, alignment: .leading)
        } else {
            shown.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension View {
    /// What every row needs from the List around it: no background of its own,
    /// and separators that begin and end with the content.
    func resourceListRow() -> some View {
        modifier(SteadyRowWidth())
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(Theme.line)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: -1))
            .alignmentGuide(.listRowSeparatorLeading) { _ in ListMetrics.rowPadding }
            .alignmentGuide(.listRowSeparatorTrailing) { $0.width - ListMetrics.rowPadding }
    }

    /// For what stands over a list: it ends where the rows end.
    func listEdges() -> some View {
        padding(.leading, ListMetrics.edge).padding(.trailing, ListMetrics.edge + ListMetrics.scroller)
    }

    /// Names a part of a row, so the tests can measure where it really stands.
    /// Does nothing in the app.
    func rowPart(_ part: String?) -> some View {
        modifier(RowPart(part: part))
    }
}

/// An always-shown scroll bar takes its room only while the list is longer than
/// the window. The rows leave that room free in a short list too, so nothing
/// moves sideways when the list grows.
private struct SteadyRowWidth: ViewModifier {
    @Environment(\.listRowsWidth) private var rowsWidth

    func body(content: Content) -> some View {
        content.frame(width: max(0, rowsWidth - 2 * (ListMetrics.edge - ListMetrics.rowPadding)), alignment: .leading)
    }
}

private struct RowPart: ViewModifier {
    let part: String?
    @Environment(\.rowPartMeter) private var meter

    func body(content: Content) -> some View {
        if let meter, let part {
            content.background {
                GeometryReader { shown in
                    Color.clear.onChange(of: shown.frame(in: .global), initial: true) { _, frame in
                        meter.report(part, frame, nil)
                    }
                }
            }
            .background {
                content.fixedSize().hidden().environment(\.rowPartMeter, nil).background {
                    GeometryReader { whole in
                        Color.clear.onChange(of: whole.size, initial: true) { _, size in
                            meter.report(part, nil, size)
                        }
                    }
                }
            }
        } else {
            content
        }
    }
}

/// Tests only: collects where a row's parts stand and how big they want to be.
@MainActor
final class RowPartMeter {
    struct Reading { var frame: CGRect = .zero; var whole: CGSize = .zero }
    private(set) var parts: [String: Reading] = [:]
    /// The hover texts of everything on the screen.
    var tips: Set<String> = []

    func report(_ part: String, _ frame: CGRect?, _ whole: CGSize?) {
        if let frame { parts[part, default: Reading()].frame = frame }
        if let whole { parts[part, default: Reading()].whole = whole }
    }
}

private struct RowPartMeterKey: EnvironmentKey { static let defaultValue: RowPartMeter? = nil }
extension EnvironmentValues {
    var rowPartMeter: RowPartMeter? {
        get { self[RowPartMeterKey.self] }
        set { self[RowPartMeterKey.self] = newValue }
    }
}

/// Secrets and configmaps: how many keys, and nothing else.
struct KeyCountRow: View {
    let name: String
    let namespace: String?
    let keys: Int
    let age: String

    var body: some View {
        let count = keys == 1 ? "1 key" : "\(keys) keys"
        ListRow(name: name, age: age, namespace: namespace, columnsWidth: ListMetrics.keys, oneLine: true,
                spoken: [name, namespace, count, "age \(age)"].compactMap { $0 }.joined(separator: ", ")) {
            RowText(part: "keys", text: count, width: ListMetrics.keys, mayCutFrom: 14)
        }
    }
}
