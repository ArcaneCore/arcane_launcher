# Arcane Launcher

A Flutter-based desktop launcher for World of Warcraft emulators, built to manage TrinityCore-style servers and launch the game client with one click. The portable release targets **Windows x64**. The Linux and macOS project files are retained.

![Flutter](https://img.shields.io/badge/Flutter-3.47+-02569B?logo=flutter) ![Dart](https://img.shields.io/badge/Dart-3.13+-0175C2?logo=dart) ![License](https://img.shields.io/badge/License-MIT-green)

## Features

- **One-click play** — starts configured services in dependency order (`mysqld` → `authserver` → `worldserver`) and launches the client once the services are ready
- **Automatic client setup** — optionally clears the selected client’s `Cache` directory and updates the login address in `realmlist.wtf` before launch
- **Service management** — start and stop individual services from Home, with readiness, process IDs and access to the current operation
- **Real-time logs** — switch between services, pause or scroll back, copy selected output, jump to the latest line and open the original log
- **Instance isolation on Windows** — verifies the host, instance, executable, PID, creation time and listening port before reusing a service. Reopens a managed session after the launcher exits. Unknown listeners remain observation-only
- **Full-window setup** — build AzerothCore from Git, unpack a local ZIP or review an existing server directory
- **Resource catalog** — browse the bundled definitions and AzerothCore Catalogue offline, preview Git, HTTPS and local sources, and choose a compatible Fork for a new instance
- **Module management** — compare listings, register local modules, check independent Git updates, pin revisions and build a reviewed selection in one pass
- **Data extraction** — refresh maps, DBC, cameras, vmaps and mmaps from a local game client with matching tools
- **Automatic discovery** — pick the server and client directories to detect programs, configs and logs. Fill in missing paths under **Advanced**
- **Multiple instances** — find an installation by name, version, mode, directory or realm from any page
- **Build environment** — inspect Windows x64 tools, verify downloads or local packages, install missing components and check installed files
- **Task history** — track checks and installations across instances, view redacted logs, cancel work and retry interrupted tasks
- **Configuration** — edit World, Auth and module files in Basic, Full or Source view. Review masked changes, compare local templates and keep a backup before saving
- **Backups & recovery** — create per-instance restore points, inspect masked diffs, recover interrupted changes and select verified files for cleanup
- **External tools** — manage local program shortcuts and pin favorites to Home
- **Theming** — choose an accent color and switch between light and dark mode. New profiles start with Arcane gold in dark mode

## Screens

Use **Switch instance** beside Play on Home or the instance picker on management pages. The top navigation collapses to icons at narrow widths. Hover over an icon to see its name and shortcut. See the [desktop design guide](DESIGN.md) for layout and interaction details.

| Shortcut | Destination |
| --- | --- |
| Alt+1 | **Home** — Play, service controls, log access and pinned tools |
| Alt+2 | **Instance info** or **Source & paths** — inspect paths, manage modules, review source updates and deploy verified candidates |
| Alt+3 | **Configuration** — filter, edit and save the selected server's files |
| Alt+4 | **External tools** — launch, pin, edit or remove shortcuts |
| Alt+5 | **Settings** — instances, appearance, build environment, extension sources, portable paths and keyboard shortcuts |
| Alt+6 | **Console** — select a local service, inspect its output, pause or resume following logs |

Only available destinations are shown. Use **Ctrl+I** to search instances, **Enter** to select the first match, **Ctrl+N** to add an instance and **Ctrl+J** to open Activity. Use **Ctrl+F** in tools or configuration, **Ctrl+S** in editors and **Esc** to dismiss a dialog. Save configuration drafts before closing the launcher.

### Resource catalog

Open **Settings → Extension sources**. Refresh the official listings once for offline browsing, or choose **Add source** and point to a [v1 catalog](docs/catalog_design.md) in a local directory, a Git repository or an HTTPS index. Check the source and review changes before saving. A failed refresh leaves the last verified snapshot available.

Use **Install from source → Choose emulator** to select a definition. **Fetch & review** shows the exact checkout and enabled modules before **Build instance**. Listings never grant permission to run code. Changing a catalog repository or branch pauses automatic builds for affected instances. Existing checkouts keep their own origin.

### Modules

Open **Alt+2 → Modules**. In **Market**, search names, repositories or translations, filter by compatibility and compare listings. **Configs** edits existing live module files, including those in prebuilt installations.

For an AzerothCore source instance, use **My modules → Inspect modules** to review Git and local sources. Add listings, Git repositories or separate local folders. **Check updates** checks tracking branches independently of the core. Choose which changes to include, then open **Changes → Review changes**. The review fetches Git copies into a private workspace.

**Save plan** records the desired selection. **Build World** and **Build all** save and compile the batch. Use all targets on first deployment or when the core and shared libraries need updating. Confirm deployment separately in **Source & paths**. Disabling or removing a module takes effect after rebuilding and deploying. Original source, configuration and database tables are retained. See the [module guide](docs/module_management.md).

### Configuration

Open **Alt+3** for World and Auth, or **Alt+2 → Modules → Configs** for active module files. Use **Basic** for documented common fields, **Full** for every key and **Source** for raw text. Switch field labels between English and Chinese. Search matches either language, keys and comments. Select a line number to locate an entry in Source.

**Ctrl+S** opens the review. Confirm the instance, file and changes before writing. Switching tabs or instances keeps drafts in memory. Use the reload button to compare a draft with disk and discard it. Closing the launcher loses unsaved drafts.

**Templates** reviews adjacent `.conf.dist` files for both services and their modules. Confirm to add missing files and keys. Existing values and custom keys stay intact. Source and backups under `<instance>/backups/config-*/` can contain plain-text credentials. Protect them and restart affected services after saving. See the [configuration guide](docs/config_management.md).

### Backups and portable upgrades

Open **Alt+2 → Backups & recovery** on a local instance. Save or discard configuration drafts and stop services first. In **History**, use **Back up configs** or **Server & database**. A paired snapshot requires a dedicated local AzerothCore database with verifiable paths and no external writers. Keep the entire backup directory private.

Select a restore point to verify its contents and review every affected file. Restoring MySQL replaces the entire data directory, including other schemas and any progress since the snapshot. **Confirm restore** preserves the current state first. After a verified restore, services remain stopped. If interrupted, return here and review the pending operation before starting services.

**Storage** shows optional cleanup targets. Review the exact selection before deleting it. **Move** checks fixed paths and links to **Settings → Portable paths**. Exit Arcane before copying the complete installation, including profiles, receipts, instance folders and backups. See the [release drill and recovery guide](docs/phase10_validation.md).

## Tech Stack

| Category | Technology |
| --- | --- |
| UI framework | Flutter with Arcane desktop controls and [cupertino_ui](https://pub.dev/packages/cupertino_ui) |
| State management | [signals](https://pub.dev/packages/signals) |
| Dependency injection | [get_it](https://pub.dev/packages/get_it) |
| Config storage | [yaml](https://pub.dev/packages/yaml) / [yaml_writer](https://pub.dev/packages/yaml_writer) |
| Window management | [window_manager](https://pub.dev/packages/window_manager) |
| File picking | [file_picker](https://pub.dev/packages/file_picker) |
| Icons | [lucide_icons_flutter](https://pub.dev/packages/lucide_icons_flutter) |

## Architecture

The launcher uses MVVM and constructor injection.

```
lib/
├── main.dart                  # Entry: window init, DI setup, data preloading
├── di.dart                    # get_it registration
├── core/                      # Executable-relative paths, task queue, process and log handling
├── feature/catalog/           # Source review, manifest validation, offline cache and resource browser
├── feature/environment/       # Pinned dependencies, verified cache, installation and task UI
├── emulator/                  # Read-only inspection and service preflight
├── feature/installation/      # Setup wizard, new databases, template generation and data extraction
├── feature/instance/          # Index, profile mapping, persistence and path inspection
├── feature/modules/           # Market, selection, compatibility, updates and build evidence
├── feature/recovery/          # Restore points, recovery journal, cleanup and move checks
├── feature/service/           # Per-instance lifecycle, readiness and recent operations
├── feature/shell/             # Navigation, instance picker and activity drawer
├── platform/windows/          # Host identity and TCP listener checks
├── page/                      # Pages
│   ├── launcher/              # Launcher home (service status + logs + one-click play)
│   ├── config/                # Emulator config (worldserver / authserver conf editing)
│   └── setting/               # Settings (servers, apps, theme)
├── view_model/                # ViewModels (signals-based reactive state)
│   ├── server_view_model.dart
│   ├── game_view_model.dart   # Instance-scoped service startup
│   ├── mysqld_view_model.dart
│   ├── world_server_view_model.dart
│   ├── auth_server_view_model.dart
│   └── ...
├── schema/                    # Data models (Server / Setting / Application)
├── model/                     # Service information model (ServiceInformation)
├── util/                      # Process utils, YAML store, discovery, legacy theme reader
├── widget/                    # Shared widgets (buttons, cards, log views, forms, etc.)
└── theme/                     # Theme and design tokens
```

## Requirements

- Flutter **3.47+** with Dart **3.13+** (see `pubspec.yaml`)
- Desktop toolchains: Windows (VS 2022 + C++), macOS (Xcode), Linux (CMake + GTK)

## Quick Start

```bash
# 1. Fetch dependencies
flutter pub get

# 2. Run (pick a platform)
flutter run -d windows
flutter run -d macos
flutter run -d linux

# 3. Build a release
flutter build windows --release
flutter build macos --release
flutter build linux --release
```

## Portable data and migration

The folder containing `arcane_launcher.exe` is the launcher root, even when a shortcut starts in another directory. Keep the full release folder together, including `arcane_service.exe`, `data/` and the DLLs.

| File | Contents |
| --- | --- |
| `config/settings.yaml` | Theme color and dark mode |
| `config/environment.yaml` | Preferred build tool folders for each source instance and the shared environment |
| `storage/tasks/`, `logs/tasks/` | Environment, build and deployment task records and rotating logs |
| `storage/versions/` | Per-instance source approvals, remote observations and candidate receipts |
| `cache/downloads/`, `tools/`, `libraries/` | Verified archives and versioned shared tools and libraries |
| `config/instances.yaml` | Stable IDs, roots, profile locations, active ID and migration version |
| `storage/profiles/<id>/instance.yaml` | Service, client, database and source paths for a registered installation |
| `config/applications.yaml` | Local program shortcuts and Home pinning. Older shortcuts default to pinned |

On first launch, review the migration preview for `servers.yaml`, `applications.yaml` and the old Windows theme. If the old working directory was elsewhere, use **Settings → Instances → Import legacy settings** and select that directory. Choose a default instance if prompted. Originals are preserved. Cancelling the preview makes no registration.

Review **Settings → Portable paths**, stop all services and exit before copying the launcher. References inside the launcher or instance are relative. Rebind missing external locations in **Settings → Instances** or **External tools**. Imported directories are inspected without running scripts or changing files. A pre-existing `.arcane/instance.yaml` can supply mappings. Saving a registration writes the launcher-local profile. Unregistering leaves the installation and profile intact.

Launcher writes keep the previous revision in `.bak` files. After an interrupted transaction, the next startup checks `config/pending.json` and rolls back unchanged transaction outputs. A read-only launcher folder allows temporary selection and path edits. Move the entire folder to a writable location to save changes.

## Usage

1. Choose a setup option on an empty Home or press **Ctrl+N** from any page. For a remote realm, choose **Add client only**. To register without discovery, choose **Enter paths manually**.
2. Use **External tools** to add and pin shortcuts.
3. Select an instance and press **Play** on Home. The launcher starts configured services in order (MySQL → Auth → World) and launches the client once they are ready.
4. For a local instance with configured services, the arrow next to Play offers **Start All Services**, **Stop All Services** and **Launch Client**. If the client is missing, use **Set up client** or use the arrow to manage services independently.
5. Open **Activity** to see operations across instances, including their target, current step and duration. You can cancel startup while waiting for services or return to the corresponding Home. Service history keeps all active and up to 24 completed operations for this session. Environment task history survives restarts.

### Set up a local instance

- **Import directory** inspects existing services, configuration, modules and data. Review the paths, select a mode if source is detected, then choose **Confirm import**. Registration leaves files and services alone.
- **Local ZIP** checks a user-supplied archive and extracts it to a new or empty directory. Verify the programs and select **Register package**. No package scripts run. The launcher treats this instance as prebuilt even when the archive contains source.
- **Install from source** checks a new location, ports and the shared build environment. Select trusted Git sources and optional modules. Choose **Build instance**, then supply the game executable next to its Data folder. Review the files, private MySQL directory and local ports before **Confirm installation**. After service checks, choose **Register & go home**. Keep the instance private. Its local configuration and database folder contain credentials.

Closing the wizard leaves queued work in **Activity**. Return to **Install from source → Resume** to continue a saved build in the same location. Keep the launcher and instance folders together until registration. To refresh individual sets after registration, stop World and choose **Extract data** in **Instance info** or **Source & paths**. Use only matching tools you trust. See the [Phase 6 validation record](docs/phase6_validation.md) for recovery and limits.

### Windows build environment

Open **Settings → Environment**. Select an AzerothCore source instance to include its existing folders. Other selections use the shared environment. Use **Choose folder** to prefer a particular installation, then **Check environment**. Only check trusted folders. The check runs Git, CMake and Visual Studio tools and compiles a small local C++ probe. Playing or importing an instance does not trigger a check.

For a missing component, use **Review install** or **Local package**. Review the target, source, size and SHA-256. Local files must match the pinned package. For offline Boost extraction, place `innoextract-1.9-windows.zip` beside the Boost installer. Arcane keeps MySQL program files separate from instance databases. Visual Studio uses a separate interactive system installer that may request administrator access and additional downloads.

Use **Activity** to review the current step, cancel at a safe point, inspect logs or retry. Cancel a running Visual Studio installation in its own window. Interrupted work never resumes automatically. Retrying an install requests confirmation again and can reuse a verified archive. See the [Phase 4 validation record](docs/phase4_validation.md) for tested versions, limitations and recovery.

### Source updates and deployment on Windows

For an AzerothCore source instance with a separate `code/` directory, open **Source & paths**. **Inspect local** works offline. **Check updates** also fetches the tracked branch into a private Git repository. **Build local code** includes current edits and local modules. **Prepare remote** uses the checked commit with the reviewed module copies. Only run trusted tools and build scripts. Select individual targets, clean rebuilds and parallelism in **Build options**. A managed instance can opt into automatic preparation after a clean check.

Use **Review deployment** to inspect the actual file, SQL, configuration and service changes. **Confirm deployment** authorizes this plan once. Server updates require matching prior SQL, live configurations and a private, self-contained local MySQL installation. Arcane stops services for a verified cold backup and temporarily starts them for validation. Tools can be deployed separately.

If a migration may have run, stop any remaining services and use **Review recovery**. Restoring the complete database loses later changes in the active instance. The failed data is retained separately. Keep `.arcane/`, the matching `backups/` and launcher receipts together. See the [Phase 5 validation record](docs/phase5_validation.md) for layout requirements, recovery and test coverage.

### Windows service controls

Each managed service runs under its own hidden host. Closing the launcher leaves it running. Choose **Stop All Services** before moving or replacing the launcher. Shutdown waits for World, then Auth, then MySQL. World receives `server shutdown 1` through its host. AzerothCore requires a positive delay. A blocked shutdown leaves the remaining services intact. If upgrading from an older host, stop existing services cleanly before replacing `arcane_service.exe`. Reopening the launcher alone reconnects to the old host. **Cancel Startup** cancels the wait and skips subsequent steps. Use **Stop All Services** separately to shut down live services.

In **Settings → Instances**, edit an instance and review **Advanced**. Select an initialized MySQL data directory and live configurations. The ports in those files override the fallback fields. Managed Windows MySQL requires support for [`--no-monitor`](https://dev.mysql.com/doc/refman/8.4/en/restart.html). For an external MySQL server, leave the MySQL executable empty and configure the database endpoints in the service configurations. Arcane only checks the external server greeting.

See the [Phase 2 validation record](docs/phase2_validation.md) for Windows service coverage and the [Phase 3 validation record](docs/phase3_validation.md) for navigation, keyboard and scaling tests.

## Troubleshooting

- **Service fails to start?** Check the selected instance in **Settings → Instances**. The database must be initialized before first use.
- **Observe only?** Hover over the service for the conflicting PID and port. Check the original application, then refresh the row. Arcane never stops an unverified process.
- **Two login database updaters?** Review `Updates.EnableDatabases` in both AzerothCore configs. Keep the login flag in at most one. Arcane does not rewrite this setting.
- **Cannot log in?** Make sure `realm_list` matches the auth server address and the client version matches the emulator.
- **Log panels empty?** Ensure the world/auth servers are configured with log file paths and the paths are set on the server profile.

## License

MIT
