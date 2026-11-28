// swift-tools-version: 6.0
import PackageDescription

// Layering (§8.1, §8.3): Domain ← Application ← Infrastructure ← App.
// Domain and Application have no AppKit or SwiftUI dependency.
let package = Package(
    name: "Context",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Context", targets: ["ContextApp"]),
    ],
    targets: [
        .target(name: "ContextDomain"),
        .target(name: "ContextApplication", dependencies: ["ContextDomain"]),
        .target(
            name: "ContextInfrastructure",
            dependencies: ["ContextDomain", "ContextApplication"],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "ContextApp",
            dependencies: ["ContextDomain", "ContextApplication", "ContextInfrastructure"]
        ),
        .testTarget(name: "ContextDomainTests", dependencies: ["ContextDomain"]),
        .testTarget(name: "ContextApplicationTests", dependencies: ["ContextApplication", "ContextDomain"]),
        .testTarget(
            name: "ContextInfrastructureTests",
            dependencies: ["ContextInfrastructure", "ContextApplication", "ContextDomain"]
        ),
    ]
)
