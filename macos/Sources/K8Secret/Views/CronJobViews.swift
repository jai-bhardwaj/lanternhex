import SwiftUI

// MARK: - List

struct CronJobsListView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        VStack(spacing: 0) {
        PaneHeader(
            title: "CronJobs",
            subtitle: state.listSubtitle(for: .cronjobs),
            changeScope: { state.namespaceMenuOpen = true })
        FilterField(prompt: "Filter cronjobs…", text: $state.cronJobSearch)
        List(state.filteredCronJobs) { cj in
            CronJobRow(cronJob: cj, showNamespace: state.allNamespaces)
                .favouriteRow(.cronjob, namespace: cj.namespace, name: cj.name)
                .vnextRow(isSelected: state.selectedCronJob?.id == cj.id)
                .onTapGesture { state.selectedCronJob = cj }
                .resourceListRow()
        }
        .id(state.listIdentity(isEmpty: state.filteredCronJobs.isEmpty))
        .vnextKeyboardSelection(items: state.filteredCronJobs, selection: $state.selectedCronJob)
        .overlay {
            if state.isInitialLoad {
                ProgressView()
            } else if let reason = state.listFailure(for: .cronjobs) {
                UnreadableListPane(type: .cronjobs, reason: reason)
            } else if state.cronJobs.isEmpty {
                EmptyPane(icon: "clock", title: "No CronJobs",
                          message: state.allNamespaces ? "No cronjobs in any namespace." : "No cronjobs in this namespace.")
            } else if state.filteredCronJobs.isEmpty {
                EmptyPane(icon: "magnifyingglass", title: "No matches",
                          message: "No results for “\(state.cronJobSearch)”.")
            }
        }
        }
        .vnextListPane()
        .motion(Motion.listChange, value: state.cronJobs)
    }
}

struct CronJobRow: View {
    @Environment(\.clusterAccent) private var accent
    let cronJob: K8sCronJob
    var showNamespace = false

    var body: some View {
        let words = [cronJob.name, showNamespace ? cronJob.namespace : "", status.text, cronJob.schedule,
                     "last run \(cronJob.lastRun)", "age \(cronJob.age)"]
        ListRow(name: cronJob.name, age: cronJob.age, namespace: showNamespace ? cronJob.namespace : nil,
                columnsWidth: ListMetrics.cronJobs,
                spoken: words.filter { !$0.isEmpty }.joined(separator: ", ")) {
            RowStatus(text: status.text, color: status.color)
            RowText(part: "schedule", text: cronJob.schedule, mono: true, width: ListMetrics.schedule, mayCutFrom: 20)
            RowText(part: "lastRun", text: cronJob.lastRun, width: ListMetrics.lastRun,
                    hint: "Last run: \(cronJob.lastRun)")
        }
    }

    private var status: (text: String, color: Color) {
        if cronJob.suspended { return ("Suspended", Theme.warn) }
        if cronJob.active > 0 { return ("Running", accent) }
        return cronJob.lastRunSucceeded ? ("Idle", Theme.ok) : ("Failed", Theme.bad)
    }
}

// MARK: - Detail

struct CronJobDetailView: View {
    @Environment(AppState.self) private var state

    enum DetailTab: String, CaseIterable { case overview = "Overview", yaml = "YAML" }
    @State private var tab = DetailTab.overview

    var body: some View {
        if let cj = state.selectedCronJob {
            VStack(spacing: 0) {
                header(cj)
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                UnderlineTabBar(tabs: DetailTab.allCases.map { ($0, $0.rawValue) }, selection: $tab)
                    .padding(.top, 6)
                switch tab {
                case .yaml:
                    ResourceYAMLView(type: .cronjobs, namespace: cj.namespace, name: cj.name)
                case .overview:
                    ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    statGrid(cj)
                    scheduleNote(cj)
                    recentRuns(cj)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .navigationTitle(cj.name)
        } else {
            ContentUnavailableView {
                Label("No CronJob Selected", systemImage: "clock")
            } description: {
                Text("Choose a cronjob to see its schedule and trigger runs.")
            }
        }
    }

    private func header(_ cj: K8sCronJob) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                headerInfo(cj)
                Spacer(minLength: 12)
                headerActions(cj)
            }
            VStack(alignment: .leading, spacing: 10) {
                headerInfo(cj)
                HStack(spacing: 8) { headerActions(cj) }
            }
        }
    }

    private func headerInfo(_ cj: K8sCronJob) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            DetailBreadcrumb(type: "cronjobs", namespace: cj.namespace)
                .padding(.bottom, 2)
            HStack(spacing: 10) {
                Text(verbatim: cj.name)
                    .font(.system(size: 17, weight: .bold, design: .monospaced))
                .kerning(-0.25)
                    .fullName()
                if cj.suspended { StatusPill(text: "Suspended", color: Theme.warn) }
            }
        }
    }

    @ViewBuilder
    private func headerActions(_ cj: K8sCronJob) -> some View {
        Button(cj.suspended ? "Resume" : "Suspend") {
            toggleSuspend(cj)
        }
        .buttonStyle(Theme.SoftPill())
        Button("Run now") {
            runNow(cj)
        }
        .buttonStyle(Theme.PrimaryPill())
        .disabled(cj.suspended)
        .tip(cj.suspended ? "Resume the schedule before running" : "Start a job outside the schedule")
    }

    private func statGrid(_ cj: K8sCronJob) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
            StatCard(label: "Schedule", value: cj.schedule, mono: true)
            StatCard(label: "Last run", value: cj.lastRun,
                     valueColor: cj.lastRunSucceeded ? nil : Theme.bad)
            // The zone is said when it is our assumption, not the cluster's word.
            StatCard(label: "Next run", value: cj.nextRunLabel,
                     suffix: cj.timeZone == nil && cj.nextRunLabel != "—" ? " UTC" : nil, mono: true)
                .tip(cj.timeZone.map { "The schedule is in \($0) time" }
                     ?? "The cron job names no time zone, so its schedule is read as UTC")
            StatCard(label: "Active now", value: "\(cj.active)")
            StatCard(label: "Age", value: cj.age)
        }
    }

    /// The prototype's Recent runs table: Started / Result / Duration.
    @ViewBuilder
    private func recentRuns(_ cj: K8sCronJob) -> some View {
        let runs = state.cronJobRuns
            .filter { $0.ownerCronJob == cj.name }
            .sorted { ($0.startTime ?? .distantPast) > ($1.startTime ?? .distantPast) }
            .prefix(6)
        if !runs.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("RECENT RUNS")
                    .font(.system(size: 10, weight: .semibold))
                    .kerning(0.8)
                    .foregroundStyle(Theme.text3)
                    .padding(.bottom, 4)
                HStack(spacing: 12) {
                    Text("STARTED").frame(maxWidth: .infinity, alignment: .leading)
                    Text("RESULT").frame(width: 100, alignment: .leading)
                    Text("DURATION").frame(width: 80, alignment: .leading)
                }
                .font(.system(size: 10.5, weight: .semibold))
                .kerning(0.5)
                .foregroundStyle(Theme.text3)
                ForEach(Array(runs)) { run in
                    HStack(spacing: 12) {
                        Text(run.startTime.map { formatAge($0) + " ago" } ?? "—")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Group {
                            if run.active {
                                StatusPill(text: "Running", color: Theme.warn, pulses: true)
                            } else if run.succeeded {
                                StatusPill(text: "Succeeded", color: Theme.ok)
                            } else {
                                StatusPill(text: "Failed", color: Theme.bad)
                            }
                        }
                        .frame(width: 100, alignment: .leading)
                        Text(run.duration)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.text2)
                            .frame(width: 80, alignment: .leading)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    private func scheduleNote(_ cj: K8sCronJob) -> some View {
        Text(cj.suspended
             ? "Suspended — scheduled runs are skipped until you resume. Anything already running finishes normally."
             : "Run now starts a job outside the schedule; the scheduled runs are unaffected.")
            .font(.system(size: 11))
            .foregroundStyle(Theme.text3)
    }

    private func toggleSuspend(_ cj: K8sCronJob) {
        if cj.suspended {
            // Resuming restores what the user already chose; no confirmation.
            Task { await state.setCronJobSuspended(cj, suspended: false) }
        } else {
            state.confirm(
                title: "Suspend \(cj.name)?",
                message: "In \(cj.namespace). Scheduled runs stop until you resume. Nothing currently running is affected.",
                confirmLabel: "Suspend",
                destructive: false
            ) { [state] in
                await state.setCronJobSuspended(cj, suspended: true)
            }
        }
    }

    private func runNow(_ cj: K8sCronJob) {
        state.confirm(
            title: "Run \(cj.name) now?",
            message: "In \(cj.namespace). Starts a job outside its \(cj.schedule) schedule. The scheduled runs are unaffected.",
            confirmLabel: "Run now",
            destructive: false
        ) { [state] in
            await state.runCronJobNow(cj)
        }
    }

}
