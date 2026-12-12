# Spaces

A macOS menu bar app that gives every desktop a name, a color and a job — and then gets you there fast.

![Spaces: Quick Switcher, Space settings and a note](docs/screenshots/0-hero.png)

> Inspired by projects in the community. Screenshots come from the app's built-in demo mode (`--demo`): six made-up Spaces, sample notes and a made-up day in the time log.

## The problem

macOS Spaces are anonymous: "Desktop 4" says nothing, Mission Control shows thumbnails too small to read, and windows drift wherever they were last dropped. With six or more desktops I spent more time hunting than working.

## What it does

- **Named Spaces.** Name, color and icon (emoji or SF Symbol) for every desktop, shown in the menu bar and as labels inside Mission Control. Names survive restarts and display changes.
- **Quick Switcher.** A Spotlight-style panel (⌘0): fuzzy search by name, 1–9 to jump, press the shortcut twice to jump back. A second tab arranges windows.
- **Window grid and layouts.** Drop windows into grid cells, save grids as layouts, assign apps to cells, Smart arrange, Rectangle-style snap shortcuts, drag tiling, move a window to another Space by dragging it onto a bar of Spaces.
- **Workspaces.** A Space can own a layout and automations: on enter, launch the apps that belong there and put every window in its cell.
- **Notes and checklists per Space.** Small floating panels that stay on their Space.
- **Automations.** On Enter / On Exit / On Click groups that launch apps, open folders, run Shortcuts or shell scripts.
- **Time tracking.** Automatic, per Space and per app, with idle and sleep detection and CSV export. Local only.

## How it works

```mermaid
flowchart LR
  CGS[SkyLight private API<br/>Space topology] --> SM[SpaceManager<br/>live Spaces + records]
  AX[Accessibility API<br/>windows] --> WE[WindowEngine]
  SM --> QS[Quick Switcher]
  SM --> MC[Mission Control labels]
  SM --> AU[Automations + Workspaces]
  WE --> GR[Grid, layouts, Smart arrange]
  AU --> WE
  SM --> TT[(Time log, SQLite)]
  CLI[spacesctl] -. Unix socket .-> SM
```

- **Private APIs, safely.** Every SkyLight symbol is loaded with `dlsym`; a missing one turns its feature off with a logged warning instead of crashing. No SIP changes, no Dock injection: Accessibility is the only permission.
- **Space identity.** macOS reassigns Space IDs after a restart or display change. Records are re-keyed by display + position so names and colors stay put.
- **Pure core.** `SpacesCore` (layout math, fuzzy search, identity re-keying, time aggregation, CSV) has no AppKit and is unit-tested.
- **Testable app.** `spacesctl` drives the running app over a Unix socket; integration and visual test scripts per build phase use it, plus a probe that reads the ground truth from the system independently.

## Screenshots

| | |
|---|---|
| ![Quick Switcher](docs/screenshots/1-quick-switcher.png) | ![Space page](docs/screenshots/2-space-page.png) |
| Quick Switcher: fuzzy search, numbers, per-Space hotkeys | A Space's page: name, color, icon, hotkey, layout, arrange on enter |
| ![Workspaces](docs/screenshots/3-workspaces.png) | ![Window grid settings](docs/screenshots/4-windows-grid.png) |
| Workspaces: every Space's layout, apps, automations and notes | Window grid, move-to-Space and drag tiling settings |
| ![Time tracking](docs/screenshots/5-time-tracking.png) | ![Shortcuts](docs/screenshots/6-shortcuts.png) |
| Time per Space and per app (demo mode never records, hence "Not tracking") | Every global shortcut, rebindable |
| ![Notes](docs/screenshots/7-notes.png) | ![Space strip](docs/screenshots/8-space-strip.png) |
| A checklist and a note pinned to the Deep work Space | The strip that appears when you hover the notch or top edge |

## Stack

| Layer | Tech |
|---|---|
| App | Swift 5.10, AppKit + SwiftUI, Swift Package Manager |
| System | SkyLight (private, via dlsym), Accessibility API, Carbon hotkeys, CGEvent taps |
| Storage | Versioned JSON in Application Support, SQLite (system libsqlite3) for the time log |
| Tests | Swift Testing unit tests, zsh integration and visual scripts driven by `spacesctl` |
| Vendored | InstantSpaceSwitcher (MIT) for instant Space switching |

## What I learned

- **Undocumented APIs need seatbelts.** Wrapping every private call so it can fail quietly kept the app alive across macOS updates.
- **Identity is the hard part.** Naming a Space is trivial; keeping that name attached to the right Space after a reboot is most of the work.
- **Make the app scriptable first.** A control socket made every feature testable without clicking, and made the demo mode and these screenshots a few lines of code.

## How to run

Requirements: macOS 14+, Xcode Command Line Tools.

```sh
make test                                   # unit tests (Swift Testing)
swift build -c release
.build/release/Spaces --demo                # try it with made-up data
.build/release/Spaces --demo --snapshot out # render the demo screens to out/*.png and quit
```

Demo mode keeps its data in `~/Library/Application Support/Spaces Demo`, shows six fake Spaces, never records time and never asks for permissions.

To install it properly (signed with a local self-signed identity so the Accessibility grant survives rebuilds):

```sh
Scripts/build.sh      # creates the "Spaces Dev" signing identity once, builds build/Spaces.app
Scripts/install.sh    # copies to /Applications and launches
```

Then grant Accessibility when asked. Turn off **System Settings › Desktop & Dock › Automatically rearrange Spaces based on most recent use** (onboarding offers a one-click fix). `make verify PHASE=12` runs the integration and visual checks against the installed app.

There is no `.env` file: the app takes no secrets or environment variables, and it makes no network calls.

## License

MIT (see [LICENSE](LICENSE)). `Vendor/InstantSpaceSwitcher` keeps its own MIT license.
