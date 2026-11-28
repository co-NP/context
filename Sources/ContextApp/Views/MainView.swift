import SwiftUI
import ContextDomain

struct MainView: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var store = store

        NavigationSplitView {
            SidebarView()
        } detail: {
            if let workspace = store.selectedWorkspace {
                // A fresh identity per workspace resets per-workspace view state.
                WorkspaceDetailView(workspace: workspace)
                    .id(workspace.id)
            } else if store.hasLoaded && store.workspaces.isEmpty {
                ContentUnavailableView {
                    Label("No Workspaces", systemImage: "square.stack.3d.up")
                } description: {
                    Text("A workspace collects the applications, files, folders, and web pages you use for one project.")
                } actions: {
                    HStack {
                        Button("Create Workspace") { store.editor = .create }
                            .buttonStyle(.borderedProminent)
                        Button("Import…") { store.importWorkspace() }
                    }
                }
            } else {
                ContentUnavailableView(
                    "No Workspace Selected",
                    systemImage: "sidebar.left",
                    description: Text("Select a workspace in the sidebar.")
                )
            }
        }
        .searchable(text: $store.searchText, placement: .sidebar, prompt: "Search Workspaces")
        .overlay(alignment: .top) {
            if store.isShowingPalette {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.15)
                        .ignoresSafeArea()
                        .onTapGesture { store.isShowingPalette = false }
                        .accessibilityHidden(true)
                    CommandPaletteView()
                        .padding(.top, 72)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: store.isShowingPalette)
        .onAppear {
            let openWindow = self.openWindow
            MainWindow.open = { openWindow(id: MainWindow.id) }
        }
        .task {
            await store.load()
            #if DEBUG
            await ScreenshotCapture.run(store: store)
            #endif
        }
        .task(id: store.selectedWorkspaceID) { await store.loadSelection() }
        .sheet(item: $store.editor) { request in
            WorkspaceEditorView(request: request)
        }
        .sheet(item: $store.activationSession) { session in
            ActivationView(session: session)
        }
        .sheet(item: $store.reportToShow) { record in
            ActivationReportView(record: record)
        }
        .sheet(isPresented: $store.isAddingURL) {
            AddURLView()
        }
        .sheet(isPresented: $store.isShowingSnapshots) {
            SnapshotsView()
        }
        .sheet(item: $store.importReview) { review in
            ImportReviewView(review: review)
        }
        .confirmationDialog(
            "Delete “\(store.pendingDeletion?.name ?? "")”?",
            isPresented: Binding(
                get: { store.pendingDeletion != nil },
                set: { if !$0 { store.pendingDeletion = nil } }
            ),
            presenting: store.pendingDeletion
        ) { workspace in
            Button("Delete Workspace", role: .destructive) {
                Task { await store.delete(workspace) }
            }
        } message: { _ in
            Text("Its resource list, snapshots, and activation history will be deleted. Your files and applications are not affected.")
        }
        .alert(
            store.alert?.title ?? "",
            isPresented: Binding(
                get: { store.alert != nil },
                set: { if !$0 { store.alert = nil } }
            ),
            presenting: store.alert
        ) { _ in
            Button("OK") {}
        } message: { alert in
            Text(alert.message)
        }
    }
}
