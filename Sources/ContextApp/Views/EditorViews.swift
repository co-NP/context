import SwiftUI
import ContextDomain

struct WorkspaceEditorView: View {
    let request: EditorRequest
    @Environment(WorkspaceStore.self) private var store
    @Environment(ShortcutManager.self) private var shortcuts
    @Environment(\.dismiss) private var dismiss
    @State private var draft: WorkspaceDraft
    @State private var errorMessage: String?
    @State private var isSaving = false

    init(request: EditorRequest) {
        self.request = request
        switch request {
        case .create: _draft = State(initialValue: WorkspaceDraft())
        case .edit(let workspace): _draft = State(initialValue: WorkspaceDraft(workspace))
        }
    }

    private var isCreating: Bool {
        if case .create = request { true } else { false }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $draft.name, prompt: Text("Graph Coloring Paper"))
                    TextField("Description", text: $draft.description, prompt: Text("Optional"), axis: .vertical)
                        .lineLimit(2...4)
                    TextField("Category", text: $draft.category, prompt: Text("Optional, for example Research"))
                }
                Section("Icon") {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 6), count: 10), spacing: 6) {
                        ForEach(WorkspaceAppearance.icons, id: \.self) { symbol in
                            Button {
                                draft.icon = symbol
                            } label: {
                                Image(systemName: symbol)
                                    .frame(width: 30, height: 30)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(draft.icon == symbol ? Color.accentColor.opacity(0.25) : .clear)
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(symbol)
                            .accessibilityAddTraits(draft.icon == symbol ? .isSelected : [])
                        }
                    }
                }
                Section {
                    if case .edit(let workspace) = request {
                        LabeledContent("Activate from any app") {
                            ShortcutRecorder(
                                shortcut: shortcuts.workspaceShortcuts[workspace.id],
                                isUnavailable: shortcuts.isUnavailable(workspaceID: workspace.id)
                            ) { shortcuts.set($0, forWorkspace: workspace) }
                        }
                    } else {
                        Text("You can give this workspace a shortcut after creating it.")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Global Shortcut")
                }
                Section("Color") {
                    HStack(spacing: 10) {
                        swatch(nil, name: "Default")
                        ForEach(WorkspaceAppearance.colors, id: \.hex) { color in
                            swatch(color.hex, name: color.name)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isCreating ? "Create" : "Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
            }
            .padding(20)
        }
        .frame(width: 500, height: 620)
    }

    private func swatch(_ hex: String?, name: String) -> some View {
        let isSelected = draft.accentColor == hex
        return Button {
            draft.accentColor = hex
        } label: {
            Circle()
                .fill(Color(hex: hex) ?? .accentColor)
                .frame(width: 20, height: 20)
                .overlay(Circle().strokeBorder(.primary, lineWidth: isSelected ? 2 : 0).padding(-4))
                .padding(4)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func save() {
        isSaving = true
        Task {
            if let message = await store.save(draft, for: request) {
                errorMessage = message
                isSaving = false
            } else {
                dismiss()
            }
        }
    }
}

struct AddURLView: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var name = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                TextField("Address", text: $address, prompt: Text("https://example.com"))
                TextField("Name", text: $name, prompt: Text("Optional"))
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
            HStack {
                Text("Opens in your default browser.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add") {
                    Task {
                        if let message = await store.addURL(address, name: name) {
                            errorMessage = message
                        } else {
                            dismiss()
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(20)
        }
        .frame(width: 440)
    }
}
