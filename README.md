# Arcane Launcher

A Flutter-based desktop launcher for World of Warcraft emulators, built to manage TrinityCore-style servers and launch the game client with one click. The portable release targets **Windows x64**. The Linux and macOS project files are retained.

![Flutter](https://img.shields.io/badge/Flutter-3.47+-02569B?logo=flutter) ![Dart](https://img.shields.io/badge/Dart-3.13+-0175C2?logo=dart) ![License](https://img.shields.io/badge/License-MIT-green)

## Features

- **One-click play** — starts configured services in dependency order (`mysqld` → `authserver` → `worldserver`) and launches the client once the services are ready
- **Automatic client setup** — optionally clears the selected client’s `Cache` directory and updates the login address in `realmlist.wtf` before launch
- **Service management** — start / stop / toggle MySQL, world server, and auth server with live status in the sidebar
- **Real-time logs** — bounded output panels with pause, selection, jump to latest and access to configured log files
- **Instance isolation on Windows** — verifies the host, instance, executable, PID, creation time and listening port before reusing a service. Reopens a managed session after the launcher exits. Unknown listeners remain observation-only
- **Auto-discovered config** — pick the server and client directories and the launcher scans the emulator root and parses conf files to fill in mysqld / worldserver / authserver paths, configs, and logs; anything not found can be set manually in the Advanced section
- **Multiple servers** — maintain any number of server profiles (paths, version, realm list, etc.) and switch between them from a dropdown
- **In-app conf editing** — read and edit `worldserver.conf` / `authserver.conf` directly
- **Applications** — add shortcuts to frequently used programs and launch them with one click
- **Theming** — custom accent color and dark / light mode

## Screens

- **Launcher** — service status, live logs, server switcher, one-click start / stop and client launch
- **Emulator Config** — edit the active server's worldserver / authserver config files
- **Settings** — server management, apps, theme

## Tech Stack

| Category | Technology |
| --- | --- |
| UI framework | Flutter ([material_ui](https://pub.dev/packages/material_ui)) |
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
├── core/                      # Executable-relative paths and boundaries
├── emulator/                  # Read-only inspection and service preflight
├── feature/instance/          # Index, profile mapping and persistence
├── feature/service/           # Per-instance lifecycle and readiness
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
| `config/instances.yaml` | Stable IDs, roots, profile locations, active ID and migration version |
| `storage/profiles/<id>/instance.yaml` | Service, client, database and source paths for a registered installation |
| `config/applications.yaml` | Local program shortcuts |

On first launch, review the migration preview for `servers.yaml`, `applications.yaml` and the old Windows theme. If the old working directory was elsewhere, use **Settings → Servers → Import legacy settings** and select that directory. Choose a default instance if prompted. Originals are preserved. Cancelling the preview makes no registration.

Review **Settings → Portable paths**, stop all services and exit before copying the launcher. References inside the launcher or instance are relative. Rebind missing external locations in **Settings → Servers** or **Settings → Apps**. Imported directories are inspected without running scripts or changing files. A pre-existing `.arcane/instance.yaml` can supply mappings. Saving a registration writes the launcher-local profile. Unregistering leaves the installation and profile intact.

Launcher writes keep the previous revision in `.bak` files. After an interrupted transaction, the next startup checks `config/pending.json` and rolls back unchanged transaction outputs. A read-only launcher folder allows temporary selection and path edits. Move the entire folder to a writable location to save changes.

## Usage

1. In **Settings → Servers**, add a server and pick the server and client directories — the launcher auto-discovers service paths, confs, and logs (expand **Advanced** to fix anything manually)
2. Add app shortcuts in **Settings → Apps** if needed
3. Back on the launcher, select a server and press **Play** — configured services start in order (MySQL → Auth → World) and the client launches once all are ready
4. The menu next to the play button offers **Start All Services**, **Stop All Services**, and **Launch Client** individually

### Windows service controls

Each managed service runs under its own hidden host. Closing the launcher leaves it running. Choose **Stop All Services** before moving or replacing the launcher. Shutdown waits for World, then Auth, then MySQL. A blocked shutdown leaves the remaining services intact. **Cancel Startup** cancels the wait and skips subsequent steps. Use **Stop All Services** separately to shut down live services.

In **Settings → Servers → Advanced**, select an initialized MySQL data directory and live configurations. The ports in those files override the fallback fields. Managed Windows MySQL requires support for [`--no-monitor`](https://dev.mysql.com/doc/refman/8.4/en/restart.html). For an external MySQL server, leave the MySQL executable empty and configure the database endpoints in the service configurations. Arcane only checks the external server greeting.

See the [Phase 2 validation record](docs/phase2_validation.md) for Windows coverage, recovery limits and test commands.

## Troubleshooting

- **Service fails to start?** Check the selected instance in **Settings → Servers**. The database must be initialized before first use (initialization is outside this launcher's scope).
- **Observe only?** Hover over the service for the conflicting PID and port. Check the original application, then refresh the row. Arcane never stops an unverified process.
- **Two login database updaters?** Review `Updates.EnableDatabases` in both AzerothCore configs. Keep the login flag in at most one. Arcane does not rewrite this setting.
- **Cannot log in?** Make sure `realm_list` matches the auth server address and the client version matches the emulator.
- **Log panels empty?** Ensure the world/auth servers are configured with log file paths and the paths are set on the server profile.

## License

MIT
