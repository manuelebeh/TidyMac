Back to the [README](../README.md).

# Command line

`tidymac` works on your Mac from a terminal with the same engines, safeguards and History as the app. It looks, except `clean` and `uninstall`, which move what you choose to the Trash, `receipt put-back`, which brings it back, and `ignore add` and `ignore remove`, which change the app's ignore list. It never asks for the administrator password and refuses to run with `sudo`: what needs the password is left for the app.

You can have it with or without the app:

- **Without the app**, with Homebrew: `brew install manuelebeh/tap/tidymac`. It installs the tool, and its completions for zsh, bash and fish, on your `PATH`.
- **Without the app**, by hand: download `tidymac-<version>.tar.gz` from the [releases page](https://github.com/manuelebeh/TidyMac/releases) and put `tidymac` in a folder of your `PATH`. The same archive holds the completions and the license.
- **With the app**: `brew install --cask manuelebeh/tap/tidymac` installs the app and puts the tool on your `PATH` (it replaces the formula above: one or the other). Otherwise, **Settings › General › Command Line › Install** links it at `~/.local/bin/tidymac`, without a password; add `~/.local/bin` to your `PATH` if your terminal does not find it. It is also inside the app:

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

## For scripts and AI agents

[`llms.txt`](../llms.txt) and [`docs/agents/SKILL.md`](agents/SKILL.md) tell an agent how to use `tidymac`: look first, preview with `--dry-run --json`, get an explicit yes from the person, only then `--yes`. They are written to be copied into an agent's instructions.

## Cleaning from the command line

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
