# TidyMac

[![CI](https://github.com/manuelebeh/TidyMac/actions/workflows/ci.yml/badge.svg)](https://github.com/manuelebeh/TidyMac/actions/workflows/ci.yml)

A native macOS app to clean, protect and speed up your Mac, built with SwiftUI. Everything runs locally, with no account and no telemetry.

TidyMac is an independent project. It is not affiliated with or endorsed by any other Mac utility vendor.

## Screenshots

TidyMac follows your Mac's light or dark appearance, or the one you pick in Settings.

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/overview-dark.png"><img src="docs/screenshots/overview-light.png" alt="The Overview screen with disk usage, live memory, processor, battery and uptime readings, and quick actions" width="49%"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/history-dark.png"><img src="docs/screenshots/history-light.png" alt="The History screen: what was removed, time saved, background item checks and the latest runs" width="49%"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/toolkit-dark.png"><img src="docs/screenshots/toolkit-light.png" alt="The Toolkit: a grid of single-purpose tools" width="49%"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/settings-dark.png"><img src="docs/screenshots/settings-light.png" alt="The Settings page with appearance, menu bar and startup options" width="49%"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/storage-map-dark.png"><img src="docs/screenshots/storage-map-light.png" alt="Storage Map on a made-up disk: a size list with the reason each item takes room, beside a bubble map" width="49%"></picture>

## Features

- **Overview**: Mac health and today's recommendations, each with a button to act on it or skip it for the day; disk usage by kind, where a click on System Data shows what hides in it (Time Machine snapshots, Apple Intelligence models, caches, developer files, local AI models, iPhone and iPad backups and updates, swap) with a way to deal with each; live readings of your Mac (memory, processor, battery, uptime), quick actions to review the Trash and purgeable space, the apps using the most memory, and one button to scan everything. Recommendations also cover pending app updates, apps unused for six months, a restart after a week of uptime and a failing drive. Opening the Overview runs the update check at most once a day.
- **Full Scan**: one scan across cleanup, protection, performance, applications and clutter, then one button to run what is ticked. Only items marked Safe are ticked; the rest is listed for you to pick.
- **Cleanup**: system junk, developer tool caches (npm, pnpm, Bun, Cargo, Gradle, uv and more), simulator runtimes, unused Docker data, old Chromium versions inside apps, old nvm, rustup, pyenv and uv versions nothing is seen to use, caches and logs of JetBrains and Android Studio versions no longer installed, old Homebrew versions and downloads (previewed with `brew cleanup -n`), Electron and sandboxed app caches, AI tool caches and logs, iPhone and iPad backups and restore images (.ipsw), unfinished browser downloads, mail attachments, Trash bins. Declutter also offers "Keep Only in iCloud": large iCloud files whose copy on this Mac can be dropped while the file stays in iCloud.
- **Protection**: suspicious launch agents and daemons, built-in protections that are turned off (Gatekeeper, FileVault, firewall, System Integrity Protection), browser privacy data, application permissions.
- **Performance**: maintenance tasks (never preselected; Reindex Spotlight is only listed when `mdutil` reports a missing or unknown index, and `tidymac maintenance` always has it), login items, background items, Time Machine snapshots. Login items are only read when you open their tool (or run `tidymac scan login-items`), since macOS may ask for permission to list them; no other scan, Full Scan included, asks for them.
- **Applications**: opens on the list of installed apps, to uninstall one with its leftovers. An app installed as a Homebrew cask can be uninstalled by Homebrew, which deletes it for good, or moved to the Trash. A second tab scans for updates from Sparkle feeds, the App Store and Homebrew casks, leftovers of removed apps (folders nothing wrote to for 30 days, or those of an app in the Trash) and unused installers. The update check sends the IDs of your App Store apps to Apple's public lookup API, and runs `brew update` when Homebrew is installed. Upgrading a cask runs `brew upgrade --cask` with analytics off. A Steam game goes with its whole folder, its Steam record and its shaders, with Steam closed; a folder several games share stays unless you tick it. A Safari web app (File › Add to Dock) is uninstalled with its own data folders, never the container all web apps share; with Full Disk Access, the data of web apps that were deleted shows up under leftovers.
- **Declutter**: large and old files, duplicates, similar images, downloads, and project build folders (node_modules, target, .venv and similar) in the folder you choose. Only those of projects untouched for three months are preselected. Git worktrees whose work is already in the main branch and that hold nothing changed are listed too, never preselected.
- **Storage Map**: a bubble map of what takes up space on your disk. Selections carry across folders and are reviewed together before they go to the Trash; essential folders are locked, system folders come with a warning, purgeable space is shown, and every removal lands in a log.
- **Each area's page** says what its last scan found and lists its tools, to scan everything or just one part (System Junk, Login Items...).
- **Toolkit**: every tool in one place, grouped by area, with search, favorites and last-scan dates. A tool opens in the area it belongs to. External Drives, only there, deletes the `.DS_Store` and `._` files the Finder and macOS leave on drives you plugged in; no scan reads those drives.
- **History**: what you removed, with what went to the Trash, what was deleted and the disk space measured as freed kept apart, time saved, past background item checks and the latest runs. Each run keeps a receipt you can export, and what it moved to the Trash can be put back, from there or from the final screen.
- **Screen Cleaning Mode**: locks the keyboard and trackpad and blanks the screen so you can wipe it.
- **Menu bar**: Mac Health at a glance, live storage, memory, battery, CPU and network with charts, Wi-Fi security, a speed test, top consumers, external drives with eject, connected Bluetooth devices, drive health, and recommendations you can act on or ignore for a while. The icon gets a dot when something needs attention.
- **Background alerts**: notifications for low disk space, a full Trash, heavy memory use, critical battery health, new suspicious background items, overfilled external drives, low device batteries, hung apps (Force Quit All asks first in the menu, and only quits the named apps that are still not responding), Chrome using too much memory, apps moved to the Trash, and a Full Scan reminder every 3, 7, 14 or 30 days. Thresholds are configurable in Settings › Notifications.
- **Automations**: rules in Settings › Automations clean the categories you choose on a schedule, or when disk space runs low, the Trash grows or a drive is connected. There are none until you add one. A rule asks through a notification first unless you set it to clean automatically. A rule that includes Trash Bins always asks, and Clean removes only what the notification found. Nothing that needs your administrator password runs this way.
- **Updates**: Settings › General shows the version and looks for a new release when you ask. It asks GitHub for the latest release and sends nothing about your Mac. A daily check with a notification is off by default. When a check finds a newer version, a card floating in the bottom right corner of the window offers it until you install it or click Later; a copy that cannot replace itself offers the download instead. "Install new versions automatically" is off by default too: it downloads the release zip, checks that it has the same app identifier, is signed by the same developer as the running copy and is accepted by Gatekeeper, and swaps it in the next time you quit TidyMac, with the old copy going to the Trash. "Install and Restart" does the same right away. "Copy Diagnostic Info" puts the TidyMac and macOS versions, the Mac model, permissions and settings on the pasteboard for a bug report. It holds no file, app or user name, and nothing is sent: you paste it where you choose.
- **Settings**: a page inside the main window (⌘,) with five tabs: General, Scanning, Applications, Notifications and Automations. General has the appearance (System, Light or Dark), sounds, Reduce Motion, recommendations, Open at Login, whether TidyMac shows in the menu bar and in the Dock, emptying a drive's Trash when you eject it from the menu (off by default, the files are deleted for good), Full Disk Access, updates, and a button that uninstalls TidyMac itself with the files it keeps.
- **Integrations**: right-click an app in Finder › Services (or Quick Actions) › Uninstall with TidyMac. Shortcuts can do the same with "Open URLs" on `tidymac://uninstall?path=/Applications/Name.app`. The Uninstaller also looks in folders you add and on plugged-in drives (Settings › Applications), and offers to clean up after an app you move to the Trash. On launch outside the Applications folder, TidyMac offers to move itself there.
- **Languages**: English and French. TidyMac follows the language set for it in System Settings › General › Language & Region.
- **Ignore List**: right-click an item in the review sheet to keep it out of future scans; manage the list by category in Settings › Scanning.

## Install

Download the DMG or ZIP from the [releases page](https://github.com/manuelebeh/TidyMac/releases) and move TidyMac to your Applications folder. It needs macOS 13 or later and runs on Apple silicon and Intel Macs.

A release that is not notarized shows a warning on first launch. Try to open the app once, then choose **Open Anyway** in System Settings › Privacy & Security. Compare the download with `SHA256SUMS.txt` from the same release first. To check that it was built by this repository's release workflow, run `gh attestation verify TidyMac-<version>.zip -R manuelebeh/TidyMac`.

## Build from source

Building needs Swift 5.9 or later (Xcode 15+ or the Command Line Tools).

```bash
swift build          # build
swift test           # run the tests
./bundle.sh          # wrap the executable in build/TidyMac.app
open build/TidyMac.app
```

Run it as an app bundle rather than with `swift run`: notifications and Open at Login need a bundle identifier.

## Permissions

- **Full Disk Access** is needed to read the Trash and some protected caches. Without it those items are skipped. TidyMac notices when you grant it: results offer a new scan, and items macOS blocked during a cleanup are removed as long as you stay on that screen.
- **Notifications** have to be allowed for TidyMac in System Settings › Notifications for alerts to show up.
- Administrator tasks, such as freeing RAM or flushing DNS, ask for your password once through the standard macOS prompt. There is no privileged helper.

## Safety

- Files go to the Trash instead of being deleted, except items already in a Trash bin and removals that need your administrator password, which have no Trash to go to.
- The executor refuses to trash anything outside your home folder, apart from apps in the Applications folder. A symbolic link counts as where it really leads.
- Removals that skip the Trash outside your home folder are limited to a fixed list: Trash bins, app bundles, system caches and logs, and what apps install in `/Library`. Apple's own items there are left alone, apart from logs.
- Before any removal, a last check refuses system folders, other users' files and the live data of iCloud sync, including through symbolic links. Items macOS protects (SIP, locked files) are not offered, so no password is asked for a removal that cannot work.
- A duplicate only goes to the Trash after both files are read again, to confirm the copy being kept is still there, separate and identical. Hard links are not counted as duplicates.
- Nothing is removed until you review the results and confirm. The one exception is an Automations rule you set to clean automatically: it moves what its categories preselect and mark Safe to the Trash. It never deletes for good: a rule that includes Trash Bins always asks first.
- An update is only installed when its app identifier, signature, developer and notarization check out, and only when TidyMac quits or you ask for it. Nothing is installed unless you turn that on or click Install and Restart.
- TidyMac does not scan for malware. It flags launch items with traits common to adware (an unsigned program, a hidden or temporary location) and shows the version of XProtect, Apple's built-in protection.
- Language files and universal binaries inside app bundles are left alone, since changing them breaks code signatures.

## Layout

```
Sources/TidyCore   scan engines, actions, history, system readings, alert rules
Sources/TidyMac    SwiftUI app: screens, menu bar tray, background monitor, settings
Sources/TidyCLI    the `tidymac` command line tool
Tests/             unit tests for the core library and the command line tool
bundle.sh          builds build/TidyMac.app
Localization/      translations, copied into the app bundle
Packaging/         release packaging, translation check, Homebrew cask and formula templates, app icon
```

## Command line

`tidymac` works on your Mac from a terminal with the same engines, safeguards and History as the app. It looks, except `clean` and `uninstall`, which move what you choose to the Trash, `receipt put-back`, which brings it back, and `ignore add` and `ignore remove`, which change the app's ignore list. It never asks for the administrator password and refuses to run with `sudo`: what needs the password is left for the app.

You can have it with or without the app:

- **Without the app**, with Homebrew, once the first stable release is out (the [tap](https://github.com/manuelebeh/homebrew-tap) holds no formula before): `brew install manuelebeh/tap/tidymac`. It installs the tool, and its completions for zsh, bash and fish, on your `PATH`.
- **Without the app**, by hand: download `tidymac-<version>.tar.gz` from the [releases page](https://github.com/manuelebeh/TidyMac/releases) and put `tidymac` in a folder of your `PATH`. The same archive holds the completions and the license.
- **With the app**: once the first stable release is out, `brew install --cask manuelebeh/tap/tidymac` installs the app and puts the tool on your `PATH` (it replaces the formula above: one or the other). Otherwise, **Settings › General › Command Line › Install** links it at `~/.local/bin/tidymac`, without a password; add `~/.local/bin` to your `PATH` if your terminal does not find it. It is also inside the app:

```bash
/Applications/TidyMac.app/Contents/Helpers/tidymac --help
```

The tool knows its version wherever it is: `tidymac --version`. Compare an archive with `SHA256SUMS.txt` from the same release, and check where it was built with `gh attestation verify tidymac-<version>.tar.gz -R manuelebeh/TidyMac`.

Releases that are not notarized are blocked by macOS the first time you run `tidymac`, as the app is: it waits, or ends with `killed`. Allow it in System Settings › Privacy & Security, then run it again. The Homebrew formula is not affected: macOS does not mark what Homebrew downloads for a formula.

| Command | What it prints |
|---|---|
| `tidymac clean [category…]` | cleans what the app cleans on its own (`--dry-run` first; see below) |
| `tidymac scan` | what the Full Scan finds |
| `tidymac scan <module>` | one module: `cleanup`, `protection`, `performance`, `applications`, `clutter` or `login-items` (`--path <folder>` to look elsewhere than your home folder) |
| `tidymac analyze [folder]` | what takes the space, and where most of it is (`--depth 1` to `5`, `--top <n>`) |
| `tidymac large [folder]` | the biggest files (`--min-size 500M`, `--unused 1y`) |
| `tidymac duplicates [folder]` | identical copies, and which one the app would keep |
| `tidymac leftovers` | support files of apps that are no longer installed, untouched for 30 days or left by an app in the Trash |
| `tidymac uninstall --list` | installed apps, their size and Homebrew cask |
| `tidymac uninstall <app> --dry-run` | what removing an app would take with it, by name, bundle id or path |
| `tidymac uninstall <app>` | moves the app and its files to the Trash (see below) |
| `tidymac receipt list` / `show <id>` | what each cleaning moved, and what is still in the Trash |
| `tidymac receipt put-back <id>` | moves it back where it was |
| `tidymac history` | past cleanups, newest first (`--limit <n>`) |
| `tidymac ignore list` | what the scans leave out |
| `tidymac ignore add <path or item id>` | leave it out of future scans, in the app too |
| `tidymac ignore remove <path or item id>` | list it again |
| `tidymac completion zsh` | the completion script for `zsh`, `bash` or `fish` |
| `tidymac maintenance list` | the maintenance tasks, and when each last ran |
| `tidymac maintenance run <id>` | one task. Only from a terminal: it asks `y/N`, then macOS asks for the administrator password in its own window (tidymac never sees it) |
| `tidymac status` | disk, memory, battery and Trash |
| `tidymac doctor` | version, Full Disk Access and the tools it found |

- Add `--json` for scripts (every command but `completion`, `ignore add` and `ignore remove`). The output carries a `schema_version`, sizes are in bytes, and an unknown value is `null`. The text output is for people and its layout can change: parse the JSON.
- In a terminal the text has colors: green for safe or done, amber for what to check, red for what is deleted for good or failed, meters for disk, memory, battery and folder sizes, and a line of next steps to type. A pipe or a file gets no colors; `NO_COLOR=1` turns them off, `CLICOLOR_FORCE=1` keeps them in a pipe.
- The app's ignore list and scan settings apply. `preselected` is what the app would tick, not a promise that removing it is safe.
- `level` says that: `safe` means nothing is deleted for good and what is needed again comes back by itself; `review` means it can cost a download, a rebuild or a setting, or it cannot be undone. `safe_bytes` adds up the safe items.
- App updates are only looked for with `--check-updates`, which asks developers' update feeds, the App Store and Homebrew. It does not refresh Homebrew's package list.
- Full Disk Access is the one of your terminal, not of the app. Without it, or when part of a scan takes too long and is left out, `scan_status` is `partial`.
- Exit codes: `0` done, `1` failed (part of a cleaning failed, or no app of that name), `2` refused (wrong arguments, no `--yes` without a terminal, or run with `sudo`), `3` not allowed to read or remove (Full Disk Access of your terminal), `130` stopped with Ctrl-C.

### For scripts and AI agents

[`llms.txt`](llms.txt) and [`docs/agents/SKILL.md`](docs/agents/SKILL.md) tell an agent how to use `tidymac`: look first, preview with `--dry-run --json`, get an explicit yes from the person, only then `--yes`. They are written to be copied into an agent's instructions.

### Cleaning from the command line

```bash
tidymac clean --dry-run            # what it would take, and why it leaves the rest
tidymac clean                      # lists it, asks, moves it to the Trash
tidymac clean --yes --json         # no question: for scripts
```

- Without a category, `clean` takes the ones the app cleans on its own: user caches, user logs, Xcode junk, broken preferences, AI junk files and the Trash. Name others (`tidymac clean docker`) to look in them too. `--dry-run --json` lists each item with an `id`, whether it is `selected`, and `skipped`: the reason it stays.
- Only items the app ticks and marks **Safe** are taken, and they go to the **Trash**. `--include-review` adds Check First items, `--permanent` adds what is deleted for good (`tidymac clean trash --permanent --yes` empties the Trash), and `--item <id>` takes one item, ticked or not (a tool that trims its own cache, such as `pnpm`, is only taken that way).
- Anything that would ask for the administrator password is listed as left for the app.
- Without a terminal, or with `--json`, nothing is removed unless you give `--yes`. Files an open app uses are left alone, and the app is named.
- Only one cleaning runs at a time, in the app or in `tidymac`. Ctrl-C stops between two items, and the receipt of what was done is still written.
- `tidymac uninstall <app>` removes the app first, then the files the app ticks, all to the Trash. It lists them and asks; without a terminal or with `--json` it needs `--yes`. `--keep <path>` leaves a file out, `--include <path>` adds one the app does not tick, and `--homebrew` has Homebrew remove an app it installed (for good). An open app, TidyMac itself, apps in system folders and anything that needs the administrator password are refused and left for the app.
- `tidymac receipt put-back <id>` (the first 8 characters of the id are enough, from `tidymac history` or `receipt list`) moves back only what is still in the Trash, unchanged, where nothing else has taken its place. `--item <path>` puts back one. History is corrected, as in the app.
- The run appears in the app's History, marked *from the Terminal*, and what went to the Trash can be put back from there.

The app itself keeps three helpers, which print and quit:

```bash
build/TidyMac.app/Contents/MacOS/TidyMac --health-check    # current readings and active alerts
build/TidyMac.app/Contents/MacOS/TidyMac --check-update    # compares this version with the latest release
build/TidyMac.app/Contents/MacOS/TidyMac --diagnostics     # the text "Copy Diagnostic Info" copies
```

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
