# Context

A project-oriented workspace manager for macOS. Group the applications,
files, folders, and web pages you use for a project into a workspace, then
reopen them all with one click.

> **Vibe coded with Claude.** This app was built through conversation with
> [Claude](https://claude.ai) in Claude Code, working from a product
> specification: Claude wrote the code, tests, and icon; I directed the
> design, reviewed the results, and made the product decisions.

## Screenshots

![Context main window with a research workspace](docs/screenshots/main.png)

| Command palette (⌘K) | Activation report |
|---|---|
| ![Command palette with recent workspaces and commands](docs/screenshots/palette.png) | ![Activation report listing each resource and its result](docs/screenshots/activation.png) |

| Snapshots | Importing a workspace |
|---|---|
| ![Snapshots of a workspace with restore actions](docs/screenshots/snapshots.png) | ![Import review showing items that need relinking](docs/screenshots/import.png) |

| Relinking moved files | |
|---|---|
| ![Workspace with a relink banner for missing files](docs/screenshots/relink.png) | |

<details>
<summary>Dark mode</summary>

![Context main window in dark mode](docs/screenshots/main-dark.png)

</details>

## Features

- **Workspaces** for each project: applications, files, folders, and web pages, in the order you want.
- **Command palette** (⌘K) to find and activate workspaces or run any command from the keyboard.
- **Menu bar item** with pinned and recent workspaces, so you can switch without opening the main window.
- **One-click activation** that opens everything, a few items at a time, and reports anything it could not open.
- **Snapshots** of a workspace's resource list, with undoable restore.
- **Import and export** of workspace definitions, with relinking for files that moved or came from another Mac.
- **Local and private**: no account, no network access, sandboxed, and no recording of your screen or documents.

## Requirements

- macOS 15 or later (provisional minimum)
- Xcode 16 or later. The scripts use `/Applications/Xcode.app` through
  `DEVELOPER_DIR`, so `xcode-select` can stay pointed at the Command Line Tools.

## Build, test, run

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

swift test                          # unit and integration tests
scripts/build-app.sh                # sandboxed build/Context.app (release)
open build/Context.app

# Development: unsandboxed, with a throwaway database and sample workspaces
CONTEXT_DATABASE_PATH=/tmp/context-dev.sqlite swift run Context --seed-sample-data
```

You can also open `Package.swift` in Xcode.

To regenerate the screenshots (debug builds only; uses sample data and
opens nothing on your Mac):

```sh
CONTEXT_DATABASE_PATH=/tmp/context-shots.sqlite \
CONTEXT_CAPTURE_SCREENSHOTS=docs/screenshots \
swift run Context --seed-sample-data
```

The sandboxed app stores its database in
`~/Library/Containers/com.example.Context/Data/Library/Application Support/Context/`.
Change the placeholder bundle identifier in `Support/Info.plist` before
distributing.

## Layout

| Target | Contents | Depends on |
|---|---|---|
| `ContextDomain` | Models, validation | Foundation |
| `ContextApplication` | Repository protocols, use cases, activation plan and engine | Domain |
| `ContextInfrastructure` | SQLite store and migrations, bookmarks, NSWorkspace activators, export | Domain, Application |
| `ContextApp` | SwiftUI app: store, views, commands, settings | all |

The domain and application layers do not import AppKit or SwiftUI. The
activation engine is tested with fake activators.

## License

MIT. See [LICENSE](LICENSE).
