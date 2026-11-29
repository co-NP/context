import SwiftUI
import ContextDomain

/// HI-004: recent activations of the selected workspace.
struct ActivationHistoryView: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Activation History of “\(store.selectedWorkspace?.name ?? "")”")
                .font(.title3.weight(.semibold))

            if store.history.isEmpty {
                ContentUnavailableView(
                    "No Activations Yet",
                    systemImage: "clock",
                    description: Text("Each time you activate this workspace, its report is kept here.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(store.history) { record in
                    Button {
                        store.showReport(fromHistory: record)
                    } label: {
                        HStack {
                            Image(systemName: icon(for: record.status))
                                .foregroundStyle(tint(for: record.status))
                                .frame(width: 18)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(record.startedAt, format: .dateTime.weekday(.abbreviated).day().month().hour().minute())
                                Text(record.summaryLines.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(record.title), \(record.startedAt.formatted(date: .abbreviated, time: .shortened))")
                }
                .listStyle(.bordered)
            }

            HStack {
                Text("Context keeps the 50 most recent activations for each workspace.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 500, height: 460)
    }

    private func icon(for status: ActivationStatus) -> String {
        switch status {
        case .completed: "checkmark.circle.fill"
        case .completedWithIssues: "exclamationmark.triangle.fill"
        case .cancelled: "xmark.circle"
        case .running: "circle.dotted"
        }
    }

    private func tint(for status: ActivationStatus) -> Color {
        switch status {
        case .completed: .green
        case .completedWithIssues: .orange
        case .cancelled, .running: .secondary
        }
    }
}

/// RS-012: a short note on a resource.
struct ResourceNoteView: View {
    let resource: WorkspaceResource
    @Environment(WorkspaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text: String

    init(resource: WorkspaceResource) {
        self.resource = resource
        _text = State(initialValue: resource.note ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Note for “\(resource.displayName)”")
                .font(.headline)
            TextEditor(text: $text)
                .font(.body)
                .frame(height: 120)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.3)))
                .accessibilityLabel("Note")
            HStack {
                Text("\(text.count)/\(WorkspaceStore.maxNoteLength)")
                    .font(.caption)
                    .foregroundStyle(text.count > WorkspaceStore.maxNoteLength ? .red : .secondary)
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    Task {
                        await store.setNote(text, for: resource.id)
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(text.count > WorkspaceStore.maxNoteLength)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
