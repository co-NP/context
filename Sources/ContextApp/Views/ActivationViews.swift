import SwiftUI
import ContextDomain
import ContextApplication

/// Activation progress and completion summary (§7.5).
struct ActivationView: View {
    @Bindable var session: ActivationSession
    @Environment(WorkspaceStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.title3.weight(.semibold))

            if session.rows.isEmpty {
                Text("This workspace has no resources yet.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if isConfirming {
                List(session.plan.steps) { step in
                    planRow(for: step)
                }
                .listStyle(.bordered)
            } else {
                List(session.rows) { row in
                    progressRow(for: row)
                }
                .listStyle(.bordered)
            }

            ForEach(summaryLines, id: \.self) { line in
                Text(line).foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                buttons
            }
        }
        .padding(20)
        .frame(width: 480, height: 440)
        .interactiveDismissDisabled(session.isRunning)
    }

    private var isConfirming: Bool {
        switch session.phase {
        case .preparing, .confirming: true
        default: false
        }
    }

    private var retryableIDs: Set<UUID> {
        Set(session.record?.retryableResourceIDs ?? [])
    }

    private var title: String {
        switch session.phase {
        case .preparing, .confirming: "Activate “\(session.workspace.name)”?"
        case .running where session.isRetrying: "Retrying: \(session.workspace.name)"
        case .running: "Activating: \(session.workspace.name)"
        case .finished(let record): record.title
        case .failed: "Activation could not start"
        }
    }

    private var summaryLines: [String] {
        switch session.phase {
        case .preparing, .confirming:
            let count = session.plannedOpenCount
            return ["Context will open \(count) \(count == 1 ? "resource" : "resources")."]
        case .running:
            return [session.isRetrying ? "Retrying failed items…" : "Opening resources…"]
        case .finished(let record):
            return record.summaryLines
        case .failed(let message):
            return [message]
        }
    }

    @ViewBuilder
    private var buttons: some View {
        switch session.phase {
        case .preparing, .confirming:
            Button("Cancel") { store.activationSession = nil }
                .keyboardShortcut(.cancelAction)
            Button("Activate") { store.start(session) }
                .keyboardShortcut(.defaultAction)
        case .running:
            Button("Cancel") { session.cancel() }
                .keyboardShortcut(.cancelAction)
        case .finished:
            if !retryableIDs.isEmpty {
                Button("Retry Failed (\(retryableIDs.count))") { store.retry(retryableIDs, in: session) }
            }
            Button("Done") { store.dismissActivation() }
                .keyboardShortcut(.defaultAction)
        case .failed:
            Button("Done") { store.dismissActivation() }
                .keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder
    private func planRow(for step: ActivationPlan.Step) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                planIcon(for: step).frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(step.resource.displayName)
                    if case .skip(let reason) = step.action {
                        Text(reason).font(.caption).foregroundStyle(.secondary)
                    } else if step.action == .confirm {
                        Text("Optional").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if step.action == .confirm {
                    Toggle("Open \(step.resource.displayName)", isOn: inclusion(for: step.id))
                        .labelsHidden()
                        .toggleStyle(.checkbox)
                }
            }
    }

    @ViewBuilder
    private func progressRow(for row: ActivationSession.Row) -> some View {
        switch session.state(for: row.id) {
        case .pending:
            HStack(spacing: 8) {
                Image(systemName: "circle").foregroundStyle(.tertiary).frame(width: 16)
                Text(row.name).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(row.name), waiting")
        case .running:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).frame(width: 16)
                Text(row.name)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(row.name), opening")
        case .done(let result):
            HStack {
                OutcomeRow(name: row.name, outcome: result.outcome, message: result.message)
                Spacer()
                if session.record != nil, retryableIDs.contains(row.id) {
                    Button("Retry") { store.retry([row.id], in: session) }
                        .controlSize(.small)
                        .accessibilityLabel("Retry \(row.name)")
                }
            }
        }
    }

    private func planIcon(for step: ActivationPlan.Step) -> some View {
        let symbol = switch step.action {
        case .open: "circle"
        case .confirm: "circle.dashed"
        case .skip: "minus.circle"
        }
        return Image(systemName: symbol).foregroundStyle(.secondary)
    }

    private func inclusion(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { session.includedOptionalIDs.contains(id) },
            set: { included in
                if included {
                    session.includedOptionalIDs.insert(id)
                } else {
                    session.includedOptionalIDs.remove(id)
                }
            }
        )
    }
}

/// The stored report for a past activation (HI-003).
struct ActivationReportView: View {
    let record: ActivationRecord
    @Environment(WorkspaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(record.title).font(.title3.weight(.semibold))
                Text(record.startedAt, format: .dateTime.weekday(.wide).day().month().hour().minute())
                    .foregroundStyle(.secondary)
            }
            List(record.results) { result in
                OutcomeRow(name: result.displayName, outcome: result.outcome, message: result.message)
            }
            .listStyle(.bordered)
            ForEach(record.summaryLines, id: \.self) { line in
                Text(line).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                if !record.retryableResourceIDs.isEmpty {
                    Button("Retry Failed (\(record.retryableResourceIDs.count))") {
                        store.retryFromReport(record)
                    }
                }
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480, height: 440)
    }
}
