import AppKit
import SwiftUI
import ContextDomain

extension ResourceType {
    var label: String {
        switch self {
        case .application: "Application"
        case .file: "File"
        case .folder: "Folder"
        case .url: "Web Page"
        case .integration: "Integration"
        }
    }

    var symbolName: String {
        switch self {
        case .application: "app"
        case .file: "doc"
        case .folder: "folder"
        case .url: "globe"
        case .integration: "puzzlepiece.extension"
        }
    }
}

extension ActivationMode {
    var label: String {
        switch self {
        case .required: "Required"
        case .optional: "Optional"
        case .manual: "Manual"
        }
    }

    var menuLabel: String {
        switch self {
        case .required: "Always Open"
        case .optional: "Optional"
        case .manual: "Open Manually"
        }
    }
}

extension ActivationPolicy.OptionalResources {
    var label: String {
        switch self {
        case .open: "Open them"
        case .ask: "Ask each time"
        case .skip: "Skip them"
        }
    }
}

extension ResourceOutcome {
    var symbolName: String {
        switch self {
        case .confirmed, .requested: "checkmark.circle.fill"
        case .skipped: "minus.circle"
        case .unavailable, .unsupported: "exclamationmark.triangle.fill"
        case .failed: "xmark.octagon.fill"
        }
    }

    var tint: Color {
        switch self {
        case .confirmed, .requested: .green
        case .skipped: .secondary
        case .unavailable, .unsupported: .orange
        case .failed: .red
        }
    }

    var label: String {
        switch self {
        case .confirmed: "Opened"
        case .requested: "Open requested"
        case .skipped: "Skipped"
        case .unavailable: "Unavailable"
        case .unsupported: "Not supported"
        case .failed: "Failed"
        }
    }
}

extension WorkspaceResource {
    var detailText: String {
        switch target {
        case .application(let bundleID, _): bundleID
        case .file(_, let path), .folder(_, let path): (path as NSString).abbreviatingWithTildeInPath
        case .url(let url): url.host() ?? url.absoluteString
        case .integration(let id, _, _): id
        }
    }

    /// The last known location of a file or folder resource.
    var relinkTarget: (path: String, isFolder: Bool)? {
        switch target {
        case .file(_, let path): (path, false)
        case .folder(_, let path): (path, true)
        case .application, .url, .integration: nil
        }
    }

    var isRelinkable: Bool { relinkTarget != nil }

    var canRevealInFinder: Bool {
        switch target {
        case .application, .file, .folder: true
        case .url, .integration: false
        }
    }
}

extension ResourceAvailability {
    /// Problems that choosing the item again can fix.
    var suggestsRelink: Bool {
        self == .missing || self == .needsRelink || self == .permissionDenied
    }
}

extension ActivationRecord {
    var summaryLines: [String] {
        var lines = [Self.count(openedCount, "resource opened", "resources opened")]
        if problemCount > 0 { lines.append(Self.count(problemCount, "resource could not be opened", "resources could not be opened")) }
        if skippedCount > 0 { lines.append(Self.count(skippedCount, "resource skipped", "resources skipped")) }
        return lines
    }

    var title: String {
        switch status {
        case .completed: "Workspace activated"
        case .completedWithIssues: "Workspace activated with issues"
        case .cancelled: "Activation cancelled"
        case .running: "Activating…"
        }
    }

    private static func count(_ n: Int, _ singular: String, _ plural: String) -> String {
        "\(n) \(n == 1 ? singular : plural)"
    }
}

extension Color {
    init?(hex: String?) {
        guard let hex, HexColor.isValid(hex), let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

enum WorkspaceAppearance {
    static let icons = [
        "square.stack.3d.up", "doc.text", "book", "graduationcap", "function",
        "chevron.left.forwardslash.chevron.right", "terminal", "hammer", "paintbrush", "chart.bar",
        "briefcase", "building.columns", "person.2", "calendar", "flask",
        "globe", "music.note", "camera", "house", "star",
    ]

    static let colors: [(name: String, hex: String)] = [
        ("Blue", "#0A84FF"), ("Purple", "#BF5AF2"), ("Pink", "#FF375F"), ("Red", "#FF453A"),
        ("Orange", "#FF9F0A"), ("Yellow", "#FFD60A"), ("Green", "#30D158"), ("Teal", "#40C8E0"),
        ("Graphite", "#8E8E93"),
    ]
}

/// Square workspace badge used in the sidebar and detail header.
struct WorkspaceBadge: View {
    let workspace: Workspace
    var size: CGFloat = 20

    var body: some View {
        Image(systemName: workspace.icon)
            .font(.system(size: size * 0.5, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(Color(hex: workspace.accentColor) ?? .accentColor)
            )
            .accessibilityHidden(true)
    }
}

struct ResourceIcon: View {
    let resource: WorkspaceResource

    var body: some View {
        Group {
            if let image = Self.image(for: resource) {
                Image(nsImage: image).resizable()
            } else {
                Image(systemName: resource.type.symbolName)
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }

    private static func image(for resource: WorkspaceResource) -> NSImage? {
        switch resource.target {
        case .application(let bundleID, let lastKnownURL):
            (NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) ?? lastKnownURL)
                .map { NSWorkspace.shared.icon(forFile: $0.path) }
        case .file(_, let path), .folder(_, let path):
            FileManager.default.fileExists(atPath: path) ? NSWorkspace.shared.icon(forFile: path) : nil
        case .url, .integration:
            nil
        }
    }
}

struct OutcomeRow: View {
    let name: String
    let outcome: ResourceOutcome
    let message: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: outcome.symbolName)
                .foregroundStyle(outcome.tint)
                .frame(width: 16)
                .accessibilityLabel(outcome.label)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                if let message, !outcome.isSuccess || message != "Open request sent." {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
