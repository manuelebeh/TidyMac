---
name: tidymac
description: Look at a Mac's disk and clean it, uninstall apps and put back what was removed, with the tidymac command line tool. Use when the person asks to free up space, clean caches, remove an app and its leftovers, or undo a cleaning on macOS.
---

# tidymac

`tidymac` is the command line tool of the TidyMac app. It uses the app's engines and safeguards and writes to the app's History. Everything it removes goes to the Trash first, unless you add `--permanent`.

## How to work

1. **Look first.** Nothing here removes anything: `tidymac status --json`, `tidymac scan --json`, `tidymac analyze <folder> --json`, `tidymac large <folder> --json`, `tidymac duplicates <folder> --json`, `tidymac leftovers --json`, `tidymac uninstall --list --json`, `tidymac history --json`.
2. **Preview.** Run the command you mean to run with `--dry-run --json`. Show the person the items: title, size, `level` (`safe` or `review`), `removal` (`trash` or `delete`), and `skipped` for what stays and why.
3. **Ask.** Wait for a clear yes to that list. Do not take a general wish ("clean my Mac") as a yes.
4. **Run.** Same command with `--yes --json`. Without a terminal, tidymac removes nothing without `--yes`.
5. **Report.** Give `moved_to_trash_bytes`, `removed_bytes`, `reclaimed_bytes` and what failed. Say that the Trash still holds what moved there. Give the receipt id so it can be put back: `tidymac receipt put-back <id> --yes`.

## What not to do

- No `sudo`. tidymac refuses to run as root, and never asks for the administrator password: what needs it is listed for the person to do in the app.
- Do not run `tidymac maintenance run`. It asks `y/N` on a terminal, then macOS opens its own password window, so someone has to be at the screen. Tell the person which task (`tidymac maintenance list`) and let them run it.
- Do not add `--include-review`, `--permanent` or `--homebrew` by yourself. `review` items cost something to get back (a download, a rebuild, a setting); `--permanent` and `--homebrew` cannot be undone.
- Do not remove an app that is open or TidyMac itself: tidymac refuses, and so should you.
- Do not treat exit status 0 as "space was freed": read the figures.
- Do not hide a partial result. `scan_status: "partial"` means the terminal lacks Full Disk Access, or part of the scan took too long.

## Exit status

0 done. 1 something failed or was left for later. 2 refused. 3 not allowed (grant Full Disk Access to the terminal: `tidymac doctor` says if it has it). 130 stopped.

## Commands that remove

```bash
tidymac clean --dry-run --json                 # what the one-click cleaning would take
tidymac clean --yes --json                     # does it, to the Trash
tidymac clean docker --dry-run --json          # name a category to look in it
tidymac clean --item <id> --include-review --dry-run --json
tidymac uninstall "App Name" --dry-run --json  # the app and its files
tidymac uninstall "App Name" --yes --json
tidymac receipt list --json
tidymac receipt put-back <id> --yes --json
```
