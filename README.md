# TidyMac

[![CI](https://github.com/manuelebeh/TidyMac/actions/workflows/ci.yml/badge.svg)](https://github.com/manuelebeh/TidyMac/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/manuelebeh/TidyMac)](https://github.com/manuelebeh/TidyMac/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-lightgrey)

A free, open source Mac cleaner, built with SwiftUI. It finds what takes room on your Mac, uninstalls apps with their
leftovers, and keeps an eye on its health. Everything runs locally: no account, no telemetry, nothing leaves your Mac.

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/overview-dark.png"><img src="docs/screenshots/overview-light.png" alt="The Overview screen: Mac health, recommendations, disk usage by kind, memory, processor, battery and uptime" width="49%"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/applications-dark.png"><img src="docs/screenshots/applications-light.png" alt="The Applications screen: installed apps as a grid of cards, to uninstall one with everything it leaves behind" width="49%"></picture>

## Why TidyMac

- **Nothing is removed without your yes.** You review what a scan found, and what you remove goes to the Trash, where
  History can put it back. Only items marked *Safe* are ticked.
- **Open source and local.** Read the code, build it yourself. The only network calls are the ones you ask for: the
  update check, and app update feeds.
- **A command line too.** `tidymac` uses the same engines, safeguards and History as the app, with `--json` for scripts.
- **English and French.**

TidyMac is an independent project. It is not affiliated with or endorsed by any other Mac utility vendor.

## What it does

- **Cleanup**: system junk, developer caches (npm, Cargo, Gradle, Docker, Xcode and more), old app and tool versions,
  Homebrew leftovers, iPhone backups, AI tool caches, Trash bins.
- **Applications**: uninstall an app with its leftovers, find updates (Sparkle, App Store, Homebrew casks), leftovers of
  apps already gone.
- **Files to Review**: large and old files, duplicates, similar images, build folders of old projects.
- **Storage Map**: your folders as blocks as large as what they weigh, coloured by what can be done about each.
- **Startup & Maintenance, Privacy & Security**: login and background items, maintenance tasks, suspicious launch items,
  disabled built-in protections.
- **Menu bar and alerts**: live health readings, and notifications for low disk space, heavy memory use or a full Trash.
- **Automations**: clean chosen categories on a schedule or when disk space runs low. None until you add one.

The full list is in [docs/features.md](docs/features.md).

## Install

**Homebrew**

```bash
brew install --cask manuelebeh/tap/tidymac
```

**Download**: get the DMG or ZIP from the [releases page](https://github.com/manuelebeh/TidyMac/releases) and move
TidyMac to your Applications folder.

It needs macOS 13 or later and runs on Apple silicon and Intel Macs.

Releases are not notarized yet, so macOS shows a warning on first launch, also for the Homebrew cask. Try to open the app once, then choose **Open
Anyway** in System Settings › Privacy & Security. Compare the download with `SHA256SUMS.txt` from the same release, or
check where it was built with `gh attestation verify TidyMac-<version>.zip -R manuelebeh/TidyMac`.

## Command line

```bash
brew install manuelebeh/tap/tidymac   # the tool alone; the app already includes it
tidymac scan                          # what a Full Scan finds
tidymac clean --dry-run               # what a cleaning would take, and why it leaves the rest
tidymac uninstall --list              # installed apps and their size
```

`tidymac` never asks for an administrator password and refuses to run with `sudo`. Every command and option is in
[docs/cli.md](docs/cli.md). AI agents should read [`llms.txt`](llms.txt).

## Permissions

- **Full Disk Access** lets TidyMac read the Trash and some protected caches. Without it those items are skipped.
- **Notifications** must be allowed in System Settings for alerts to show.
- Administrator tasks, such as flushing DNS, ask for your password through the standard macOS prompt. There is no
  privileged helper.

## Safety

Files go to the Trash instead of being deleted. The executor refuses anything outside your home folder (apart from
apps), system folders, other users' files and the live data of iCloud sync, including through symbolic links. A
duplicate is only trashed after both files are read again. TidyMac does not scan for malware. The full list of
safeguards is in [docs/safety.md](docs/safety.md), and every mistake TidyMac made, with the test that now catches it, is
in [docs/safety-notes.md](docs/safety-notes.md).

## Build from source

You need Swift 6.0 or later (Xcode 16+ or its Command Line Tools).

```bash
swift build          # build
swift test           # run the tests
./bundle.sh          # wrap the executable in build/TidyMac.app
open build/TidyMac.app
```

Run it as an app bundle rather than with `swift run`: notifications and Open at Login need a bundle identifier.

```
Sources/TidyCore   scan engines, actions, history, system readings, alert rules
Sources/TidyMac    SwiftUI app: screens, menu bar tray, background monitor, settings
Sources/TidyCLI    the `tidymac` command line tool
Tests/             tests of the core library, the command line tool and the app's screens
Packaging/         release packaging, translation check, Homebrew templates, app icon
```

## Contributing

Bug reports, ideas and pull requests are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md). To report a security problem,
see [SECURITY.md](SECURITY.md). **Settings › General › Copy Diagnostic Info** gives you what a bug report needs.

## Support

TidyMac is free, and nothing in it is reserved for people who pay. If it helps you, you can
[buy its author a coffee on Ko-fi](https://ko-fi.com/manuelebeh).

## License

[MIT](LICENSE)
