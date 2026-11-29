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

| Relinking moved files | Retrying failed items |
|---|---|
| ![Workspace with a relink banner for missing files](docs/screenshots/relink.png) | ![Activation report with Retry buttons for an item that could not be opened](docs/screenshots/retry.png) |

<details>
<summary>Dark mode</summary>

![Context main window in dark mode](docs/screenshots/main-dark.png)

</details>

## Features

- **Workspaces** for each project: applications, files, folders, and web pages, in the order you want, with optional groups and notes.
- **Open With**: choose which app opens a file or folder, for example your code editor for a repository.
- **Close a workspace** to hide its apps when you switch projects.
- **Command palette** (⌘K) to find and activate workspaces or run any command from the keyboard.
- **Menu bar item** with pinned and recent workspaces, so you can switch without opening the main window.
- **Global shortcuts** that work from any app: show Context, open the palette, or activate a specific workspace. No extra permissions needed.
- **One-click activation** that opens everything, a few items at a time, and reports anything it could not open.
- **Snapshots** of a workspace's resource list, with undoable restore.
- **Retry** for items that could not be opened, from the activation report or any past report.
- **Window restoration** (experimental): save window positions in a snapshot and put windows back when activating. Optional; needs Accessibility permission.
- **Import and export** of workspace definitions, with relinking for files that moved or came from another Mac. Moved files are followed automatically.
- **Templates and sharing**: save a workspace as a template, or share its definition with AirDrop, Mail, or Messages.
- **Links for automation**: `contextapp://activate?name=…` works with the Shortcuts app (Open URL), Focus automations, and scripts.
- **Start-up options**: open at login, show the last used workspace, or activate a default workspace.
- **Activation history** and a privacy-safe diagnostics export.
- **Local and private**: no account, no network access, sandboxed, and no recording of your screen or documents.

## Keyboard shortcuts

| Keys | Action |
|---|---|
| ⌘K | Command palette |
| ⌘N | New workspace |
| ⇧⌘I | Import a workspace |
| ⌘↩ | Activate the selected workspace |
| ⌥⌘W | Close (hide) the workspace's apps |
| ⌘E | Edit workspace |
| ⌘D | Duplicate workspace |
| ⌘S | Snapshots |
| ⌘Y | Activation history |
| ⇧⌘O | Add files |
| ⇧⌘L | Add a web page |
| ⌘⌫ | Delete workspace |
| ⌘, | Settings |

Global shortcuts that work from any app are set in **Settings → Shortcuts**
(show Context, command palette, snapshots) and in a workspace's **Edit** sheet
(activate that workspace). Menu shortcuts can be changed in System Settings →
Keyboard → Keyboard Shortcuts → App Shortcuts.

## Links and automation

Context handles `contextapp://` links, so the Shortcuts app (**Open URL**),
Focus automations, launchers, and scripts can drive it:

| Link | Effect |
|---|---|
| `contextapp://activate?name=Thesis` | Activate the workspace named "Thesis" (case-insensitive) |
| `contextapp://activate?id=<uuid>` | Activate a workspace by identifier; stable across renames |
| `contextapp://show?name=Thesis` | Bring Context forward with that workspace selected |
| `contextapp://palette` | Open the command palette |

Use **Copy Activation Link** on a workspace to get its link. By default,
Context shows what a link will open and asks first; you can allow links to
activate directly in **Settings → Activation**.

## Permissions and privacy

- **No permissions are needed** for workspaces, activation, snapshots,
  import and export, the menu bar item, or global shortcuts.
- **Accessibility** is optional and used only for experimental window
  restoration (**Settings → Windows**). Context reads and sets window
  position and size for apps in your workspaces, never window titles or
  contents.
- Files and folders are opened through security-scoped bookmarks to items
  you chose. Nothing leaves your Mac; Context makes no network requests.
- **Help → Export Diagnostics…** writes counts and results only: no
  workspace names, paths, web addresses, or notes.

## Known limitations

- **Closing a workspace hides its apps.** The App Sandbox does not let one
  app quit another, so **Quit Apps** is offered only in a non-sandboxed build.
  Context never closes documents or web pages.
- **Window restoration is experimental** and has not yet been verified
  inside the sandbox with real windows.
- **Native Shortcuts actions (App Intents)** need an Xcode project build;
  until then, use the links above with the **Open URL** action.
- AppKit logs a harmless "reentrant operation in its NSTableView delegate"
  warning once at launch. The cause is not yet identified.

## Requirements

- macOS 15 or later, on Apple silicon or Intel
- Xcode 16 or later. The scripts use `/Applications/Xcode.app` through
  `DEVELOPER_DIR`, so `xcode-select` can stay pointed at the Command Line Tools.

## Build, test, run

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

swift test                          # unit and integration tests
scripts/build-app.sh                # sandboxed build/Context.app (release, this Mac's architecture)
UNIVERSAL=1 scripts/build-app.sh    # Apple silicon and Intel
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

The sandboxed app (`io.github.co-np.context`) stores its database in
`~/Library/Containers/io.github.co-np.context/Data/Library/Application Support/Context/`.

## Releasing

Releases are signed with `scripts/release.sh`: `appstore` for the Mac App
Store, or `developer-id` for a notarized direct download. Both build a
universal app. See [docs/RELEASING.md](docs/RELEASING.md) for the decisions
and the one-time setup.

## Layout

| Target | Contents | Depends on |
|---|---|---|
| `ContextDomain` | Workspaces, resources, groups, snapshots, templates, activation records, validation | Foundation |
| `ContextApplication` | Repository protocols, use cases, activation plan and engine, snapshots, search ranking, links | Domain |
| `ContextInfrastructure` | SQLite store and migrations, bookmarks and relinking, NSWorkspace activators, window service, global hot keys, import/export, diagnostics | Domain, Application |
| `ContextApp` | SwiftUI app: windows, menu bar item, command palette, commands, settings | all |

The domain and application layers do not import AppKit or SwiftUI. The
activation engine is tested with fake activators, and the test suite (111
tests) also covers persistence, migrations, relinking, links, and the
diagnostics privacy guarantees.

## License

MIT. See [LICENSE](LICENSE).
