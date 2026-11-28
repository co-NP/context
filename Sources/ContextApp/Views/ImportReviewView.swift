import SwiftUI
import ContextDomain

/// Shows a validated definition before anything is saved (IM-003).
struct ImportReviewView: View {
    let review: ImportReview
    @Environment(WorkspaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                WorkspaceBadge(workspace: review.workspace, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Import “\(review.workspace.name)”?")
                        .font(.title3.weight(.semibold))
                    Text("From \(review.sourceName) · \(count(review.resources.count, "resource"))")
                        .foregroundStyle(.secondary)
                }
            }
            if !review.workspace.description.isEmpty {
                Text(review.workspace.description)
                    .foregroundStyle(.secondary)
            }

            if review.resources.isEmpty {
                Text("This workspace has no resources.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(review.resources) { resource in
                    HStack(spacing: 10) {
                        ResourceIcon(resource: resource)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(resource.displayName).lineLimit(1)
                            Text("\(resource.type.label) · \(resource.detailText)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        status(for: review.availability[resource.id])
                    }
                    .accessibilityElement(children: .combine)
                }
                .listStyle(.bordered)
            }

            VStack(alignment: .leading, spacing: 4) {
                if review.relinkCount > 0 {
                    Text("\(count(review.relinkCount, "item")) can’t be found on this Mac. \(review.relinkCount == 1 ? "It" : "They") will be imported, and you can relink \(review.relinkCount == 1 ? "it" : "them") afterwards.")
                }
                if review.notInstalledCount > 0 {
                    Text("\(count(review.notInstalledCount, "application")) \(review.notInstalledCount == 1 ? "is" : "are") not installed.")
                }
                Text("Importing creates a new workspace. Your existing workspaces are not changed.")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Import") { Task { await store.confirmImport(review) } }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 540, height: 500)
    }

    @ViewBuilder
    private func status(for availability: ResourceAvailability?) -> some View {
        switch availability {
        case .available?:
            Image(systemName: "checkmark.circle")
                .foregroundStyle(.secondary)
                .accessibilityLabel("Available")
        case let other? where other.suggestsRelink:
            Text("Needs relinking").font(.caption).foregroundStyle(.orange)
        case .applicationNotInstalled?:
            Text("Not installed").font(.caption).foregroundStyle(.orange)
        case let other?:
            Text(other.explanation).font(.caption).foregroundStyle(.orange).lineLimit(1)
        case nil:
            EmptyView()
        }
    }

    private func count(_ n: Int, _ noun: String) -> String {
        "\(n) \(noun)\(n == 1 ? "" : "s")"
    }
}
