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

            if session.plan.steps.isEmpty {
                Text("This workspace has no resources yet.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(session.plan.steps) { step in
                    row(for: step)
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

    private var title: String {
        switch session.phase {
        case .preparing, .confirming: "Activate “\(session.workspace.name)”?"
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
            return ["Opening resources…"]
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
        case .finished, .failed:
            Button("Done") { store.dismissActivation() }
                .keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder
    private func row(for step: ActivationPlan.Step) -> some View {
        switch session.phase {
        case .preparing, .confirming:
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
        case .running, .finished, .failed:
            switch session.state(for: step.id) {
            case .pending:
                HStack(spacing: 8) {
                    Image(systemName: "circle").foregroundStyle(.tertiary).frame(width: 16)
                    Text(step.resource.displayName).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(step.resource.displayName), waiting")
            case .running:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).frame(width: 16)
                    Text(step.resource.displayName)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(step.resource.displayName), opening")
            case .done(let result):
                OutcomeRow(name: step.resource.displayName, outcome: result.outcome, message: result.message)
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
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480, height: 440)
    }
}
