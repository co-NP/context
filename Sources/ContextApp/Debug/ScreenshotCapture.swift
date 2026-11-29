#if DEBUG
import AppKit
import SwiftUI
import ContextDomain
import ContextApplication
import ContextInfrastructure

/// Development tool that renders README screenshots from the app's own
/// windows, so no Screen Recording permission is needed. Debug builds only.
///
///   CONTEXT_DATABASE_PATH=/tmp/shots.sqlite CONTEXT_CAPTURE_SCREENSHOTS=docs/screenshots \
///     swift run Context --seed-sample-data
///
/// The folder comes from an environment variable because AppKit treats a
/// path in the launch arguments as a document to open, and SwiftUI then
/// skips opening the main window.
///
/// Activation uses `DemoActivator`, so nothing is launched or opened.
@MainActor
enum ScreenshotCapture {
    static let environmentKey = "CONTEXT_CAPTURE_SCREENSHOTS"

    static var outputDirectory: URL? {
        guard let path = ProcessInfo.processInfo.environment[environmentKey], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static var isEnabled: Bool { outputDirectory != nil }

    static func run(store: WorkspaceStore) async {
        guard let directory = outputDirectory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        await pause(1)
        // The title follows the selected workspace, so match the scene identifier.
        let visible = NSApp.windows.filter { $0.isVisible && $0.styleMask.contains(.titled) }
        guard let window = visible.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true })
            ?? visible.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
        else {
            print("ScreenshotCapture: main window not found")
            NSApp.terminate(nil)
            return
        }
        window.setFrame(NSRect(x: 80, y: 80, width: 1040, height: 660), display: true)

        // Main window, light and dark, with groups and a note.
        store.selectedWorkspaceID = store.workspaces.first?.id
        await pause(0.6)
        if store.groups.isEmpty {
            _ = await store.addGroup(named: "Writing")
            _ = await store.addGroup(named: "Reading")
            let writing = store.groups.first { $0.title == "Writing" }?.id
            let reading = store.groups.first { $0.title == "Reading" }?.id
            let ids = { (names: [String]) in Set(store.resources.filter { names.contains($0.displayName) }.map(\.id)) }
            await store.moveResources(ids(["TextEdit", "Preview"]), toGroup: writing)
            await store.moveResources(ids(["Graph coloring", "arXiv: Combinatorics"]), toGroup: reading)
            if let arxiv = store.resources.first(where: { $0.displayName == "arXiv: Combinatorics" }) {
                await store.setNote("New submissions in combinatorics, checked weekly.", for: arxiv.id)
            }
        }
        for (name, appearance) in [("main", NSAppearance.Name.aqua), ("main-dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            await pause()
            capture(window, as: name, in: directory)
        }
        NSApp.appearance = NSAppearance(named: .aqua)

        // Activation report.
        store.beginActivation()
        for _ in 0..<50 {
            if case .finished = store.activationSession?.phase { break }
            await pause(0.1)
        }
        await pause()
        capture(window, as: "activation", in: directory)
        store.dismissActivation()

        // A report with an item that could not be opened, offering Retry.
        if let admin = store.workspaces.first(where: { $0.name == "Department Administration" }) {
            let previous = store.selectedWorkspaceID
            store.selectedWorkspaceID = admin.id
            await pause(0.5)
            store.beginActivation(of: admin)
            for _ in 0..<50 {
                if case .finished = store.activationSession?.phase { break }
                await pause(0.1)
            }
            await pause()
            capture(window, as: "retry", in: directory)
            store.dismissActivation()
            store.selectedWorkspaceID = previous
            await pause(0.5)
        }

        // Snapshots.
        _ = await store.saveSnapshot(named: "First full draft")
        _ = await store.saveSnapshot(named: "Submitted version")
        store.isShowingSnapshots = true
        await pause()
        capture(window, as: "snapshots", in: directory)
        store.isShowingSnapshots = false

        // Command palette.
        store.isShowingPalette = true
        await pause()
        capture(window, as: "palette", in: directory)
        store.isShowingPalette = false
        await pause(0.4)

        // Import review, then the relink banner after importing.
        if let file = try? writeDemoExport() {
            await store.prepareImport(from: file)
            await pause()
            capture(window, as: "import", in: directory)
            if let review = store.importReview {
                await store.confirmImport(review)
                await pause(2)
                capture(window, as: "relink", in: directory)
            }
        }

        print("ScreenshotCapture: wrote screenshots to \(directory.path)")
        NSApp.terminate(nil)
    }

    // MARK: Rendering

    private static func pause(_ seconds: Double = 1.2) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    /// Renders the window (and any sheet) with rounded corners and a soft
    /// shadow on a transparent background, at the screen's scale.
    private static func capture(_ window: NSWindow, as name: String, in directory: URL) {
        guard let base = render(window) else { return }
        var layers = [(image: base, frame: NSRect(origin: .zero, size: window.frame.size))]
        if let sheet = window.attachedSheet, let image = render(sheet) {
            let origin = NSPoint(x: sheet.frame.minX - window.frame.minX, y: sheet.frame.minY - window.frame.minY)
            layers.append((image, NSRect(origin: origin, size: sheet.frame.size)))
        }

        let padding: CGFloat = 40
        let scale = window.backingScaleFactor
        let size = NSSize(width: window.frame.width + padding * 2, height: window.frame.height + padding * 2)
        guard let output = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return }
        output.size = size

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: output)
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            for (index, layer) in layers.enumerated() {
                let rect = layer.frame.offsetBy(dx: padding, dy: padding)
                let radius: CGFloat = index == 0 ? 12 : 10
                let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow()
                shadow.shadowColor = NSColor.black.withAlphaComponent(index == 0 ? 0.28 : 0.35)
                shadow.shadowBlurRadius = index == 0 ? 24 : 18
                shadow.shadowOffset = NSSize(width: 0, height: -8)
                shadow.set()
                NSColor.windowBackgroundColor.setFill()
                path.fill()
                NSGraphicsContext.restoreGraphicsState()

                NSGraphicsContext.saveGraphicsState()
                path.addClip()
                layer.image.draw(in: rect)
                NSGraphicsContext.restoreGraphicsState()

                NSColor.separatorColor.setStroke()
                path.lineWidth = 0.5
                path.stroke()
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        let url = directory.appendingPathComponent("\(name).png")
        try? output.representation(using: .png, properties: [:])?.write(to: url)
    }

    private static func render(_ window: NSWindow) -> NSImage? {
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(rep)
        return image
    }

    // MARK: Demo content

    /// A definition exported "from another Mac": its files are not here.
    private static func writeDemoExport() throws -> URL {
        let workspace = Workspace(
            name: "Thesis Writing",
            description: "Chapters, figures, and references for the thesis.",
            icon: "book",
            accentColor: "#BF5AF2",
            category: "Research"
        )
        let base = "/Users/researcher/Documents/Thesis"
        let resources = [
            WorkspaceResource(workspaceID: workspace.id, displayName: "thesis.tex",
                              target: .file(bookmark: Data(), lastKnownPath: "\(base)/thesis.tex"), sortOrder: 0),
            WorkspaceResource(workspaceID: workspace.id, displayName: "Figures",
                              target: .folder(bookmark: Data(), lastKnownPath: "\(base)/Figures"), sortOrder: 1),
            WorkspaceResource(workspaceID: workspace.id, displayName: "Preview",
                              target: .application(bundleID: "com.apple.Preview", lastKnownURL: nil), sortOrder: 2),
            WorkspaceResource(workspaceID: workspace.id, displayName: "Reference Manager",
                              target: .application(bundleID: "com.example.reference-manager", lastKnownURL: nil),
                              mode: .optional, sortOrder: 3),
            WorkspaceResource(workspaceID: workspace.id, displayName: "arXiv",
                              target: .url(URL(string: "https://arxiv.org")!), sortOrder: 4),
        ]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Thesis Writing.json")
        try WorkspaceExportCodec.encode(workspace, resources: resources).write(to: url)
        return url
    }
}

/// Reports plausible results without launching or opening anything.
struct DemoActivator: ResourceActivator {
    private let real = ActivatorRegistry.system()

    func availability(of resource: WorkspaceResource) async -> ResourceAvailability {
        await real.availability(of: resource)
    }

    func activate(_ resource: WorkspaceResource, context: ActivationContext) async throws -> ResourceActivationResult {
        let startedAt = Date()
        try await Task.sleep(for: .milliseconds(150))
        switch resource.target {
        case .application:
            return ResourceActivationResult(resource: resource, outcome: .confirmed, message: "Launched.", startedAt: startedAt)
        case .url:
            return ResourceActivationResult(resource: resource, outcome: .requested, message: "Opened in the default browser.", startedAt: startedAt)
        case .file, .folder, .integration:
            return ResourceActivationResult(resource: resource, outcome: .requested, message: "Open request sent.", startedAt: startedAt)
        }
    }
}
#endif
