import SwiftUI

/// The cross-cutting event feed: everything the cluster said recently, newest
/// first, with warnings separable — the view the per-resource Events tabs
/// can't give.
struct EventsFeedView: View {
    @Environment(AppState.self) private var state
    @State private var warningsOnly = false

    private var shown: [K8sEvent] {
        warningsOnly ? state.clusterEvents.filter { $0.type != "Normal" } : state.clusterEvents
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                PageTitle(title: "Events",
                          subtitle: "\(state.context) · \(state.namespaceListRefused ? state.namespaceScopeName : "all namespaces") · newest first")
                Spacer(minLength: 12)
                Toggle("Warnings only", isOn: $warningsOnly)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .fixedSize()
                    .rowPart("switch")
            }
            .listEdges()
            .padding(.top, 20)
            .padding(.bottom, 12)

            Divider()

            if state.loadingClusterEvents && state.clusterEvents.isEmpty {
                Spacer(); ProgressView().frame(maxWidth: .infinity); Spacer()
            } else if let reason = state.clusterEventsError {
                ContentUnavailableView {
                    Label("Couldn't read events", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.text)
                } description: {
                    Text("In \(state.namespaceScopeName): \(reason).").foregroundStyle(Theme.text2)
                }
            } else if shown.isEmpty {
                ContentUnavailableView {
                    Label(warningsOnly ? "No warnings" : "No events",
                          systemImage: warningsOnly ? "checkmark.circle" : "waveform.path.ecg").foregroundStyle(Theme.text)
                } description: {
                    Text(warningsOnly ? "Nothing needs attention right now."
                                      : "The cluster hasn't reported anything recently.").foregroundStyle(Theme.text2)
                }
            } else {
                List(shown) { event in
                    EventFeedRow(event: event)
                        .resourceListRow()
                        .background { if event.id == shown.first?.id { TracklessScrollBar() } }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle("Events")
        .task { await state.loadClusterEvents() }
        .refreshable { await state.loadClusterEvents() }
        .motion(Motion.listChange, value: state.clusterEvents)
    }
}

struct EventFeedRow: View {
    let event: K8sEvent

    private var isWarning: Bool { event.type != "Normal" }

    private var spoken: String {
        ["\(isWarning ? "Warning" : "Event"): \(event.reason)", event.about, event.message,
         event.count > 1 ? "\(event.count) times" : "", event.lastSeen.map { formatAge($0) + " ago" } ?? ""]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(event.lastSeen.map { formatAge($0) + " ago" } ?? "—")
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(Theme.text3)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .rowPart("time \(event.id)")
                .frame(width: 70, alignment: .leading)
                .padding(.top, 1)

            RoundedRectangle(cornerRadius: 2)
                .fill(isWarning ? Theme.warn : Theme.ok)
                .frame(width: 3)
                .rowPart("bar \(event.id)")

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: event.reason)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isWarning ? Theme.warn : Theme.text3)
                        .lineLimit(1)
                        .layoutPriority(1)
                        .rowPart("reason \(event.id)")
                    if event.count > 1 {
                        Text("×\(event.count)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.text3)
                            .fixedSize()
                    }
                    if !event.about.isEmpty {
                        Text("· \(event.about)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.text3)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .rowPart("about \(event.id)")
                            .tip(event.about)
                    }
                }
                Text(event.message)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Theme.text2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .rowPart("message \(event.id)")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 9)
        .padding(.horizontal, ListMetrics.rowPadding)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spoken)
    }
}
