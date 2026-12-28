# Contributing to TidyMac

Thanks for helping out. Bug reports, ideas and pull requests are all welcome.

## Reporting a bug

Open an issue with:

- your macOS version and Mac model,
- what you did, what you expected and what happened,
- whether Full Disk Access and notifications are allowed for TidyMac,
- for a wrong scan result, the output of `/Applications/TidyMac.app/Contents/Helpers/tidymac scan <module>` (it never changes anything).

Please do not paste personal file names or paths you would rather keep private.

For a security problem, do not open a public issue: follow [SECURITY.md](SECURITY.md).

## Setting up

You need Swift 6.0 or later (Xcode 16+ or its Command Line Tools). The app itself runs on macOS 13 and later.

```bash
git clone git@github.com:manuelebeh/TidyMac.git
cd TidyMac
swift build
swift test
./bundle.sh && open build/TidyMac.app
```

Use the app bundle rather than `swift run`: notifications and Open at Login need a bundle identifier.

## Making a change

1. Fork the repository and create a branch from `main`.
2. Keep the change focused. One fix or feature per pull request.
3. Add or update tests in `Tests/TidyCoreTests` when you change logic in `Sources/TidyCore`. Rules that decide what is shown, selected or reported should be pure functions that can be tested without touching the real system.
4. Run `./test.sh` (build, tests, translations, compiler warnings, lint) and make sure the app still builds with `./bundle.sh`.
5. Open a pull request that explains what changed and why. Screenshots help for UI changes. GitHub Actions runs the build and tests on it.

## Commit messages

Follow [Conventional Commits](https://www.conventionalcommits.org/):

```
<type>(<scope>): <short summary in the imperative>
```

Types: `feat`, `fix`, `refactor`, `perf`, `test`, `docs`, `build`, `chore`. The scope is usually `core`, `ui`, `tray` or `cli`, or the screen or subject when that says more, such as `overview`, `settings`, `automations`, `uninstall`, `privacy`, `l10n` or `release`; it can be left out. Keep commits small and each one buildable.

## Labels

The labels are listed in `.github/labels.json`; the `Labels` workflow creates and updates them when that file changes on `main`. The bug and feature forms ask for an Area and, for a bug, a kind and a severity, and the `Issue labels` workflow turns the answers into labels:

- `area:*` says which part of TidyMac it concerns.
- `severity:S0` to `S3` says how bad it is. S0 is something removed or exposed that should not have been, or a security flaw.
- `safety` marks a bug where TidyMac removed or offered something it should not have. It is looked at first, and its fix adds an entry to `docs/safety-notes.md` (see the safety rules above).

To add a label, add it to `labels.json`; if a form dropdown should set it, add the option with the same name before the colon.

## Code guidelines

- Match the style of the surrounding code: naming, comment density and idioms.
- `TidyCore` holds logic and has no UI. `TidyMac` holds SwiftUI views and system integration. `TidyCLI` holds the command line tool, in English only.
- Comments explain why, not what.
- Code that is `async` calls the `async` `Shell.run` (it waits on its own thread, and ends the program when the task is cancelled), and blocking work goes through `withDeadline`, `readInBackground` (a reading for a screen or a scan, stopped when the screen is left or the scan is) or `Cancellation.offload`, never straight on the task pool, which `Task.detached` also is. A command that only reads uses `Shell.run`'s default time limit, so a hung tool cannot freeze a scan. Pass `timeout: nil` only for what the user asked for. Log with `Log` (the system log), never `print`, and keep names of files and apps `privacy: .private`. `print` is only for what is meant for a terminal: `tidymac`, and the command line flags of the app in `App.swift`.

## Translations

The English text in the code is the key. `Text("Scan")` and similar SwiftUI literals are translated as they are. A `String` that ends up on screen goes through `String(localized: "Scan")`, including the ones in `TidyCore`.

- Write whole sentences. Do not assemble a text from pieces, since word order changes between languages.
- Never compare a displayed text in code or save it as a setting. Keep a fixed value and give it a `title` for display.
- Add a new text's translation to `Localization/fr.lproj/Localizable.strings`. A text with a count goes in `Localizable.stringsdict`, for both English and French.
- Run `Packaging/check-translations.sh`. CI runs it too. It fails on a missing or outdated translation, and on format specifiers that do not match.

To add a language, create `Localization/<code>.lproj` with the same files as `fr.lproj` and add the code to `CFBundleLocalizations` in `bundle.sh`.

## Safety rules

TidyMac deletes files on people's machines, so these are not negotiable:

- Every action goes through `Executor`. Do not delete, move or run commands from anywhere else. The exceptions are the files that remove their own: installing TidyMac itself (`MoveToApplications`), which applies the same `RemovalGuard` check; the `tidymac` link (`CommandLineLink`), which only ever replaces a link to a TidyMac's tool; the oldest receipts (`Receipts`); the staging folder and the swap of an update (`UpdateInstaller`); and the line of the administrator script that `Executor` runs (`LaunchJobs`), and the empty home folder `Paths` makes for a test run (`Model`). `SourceBansTests` fails when another file calls `removeItem`, `trashItem`, `unlink` or `rm`, and when a file of that list stops needing its place.
- `git` and `xcrun` open the installer of the developer tools when they are missing. Only `DeveloperTools` names them, and it answers nothing unless `xcode-select -p` said they are installed. Do not read a property list with `plutil -p`, and do not use `tmutil`'s deletion verbs (see `docs/safety-notes.md`).
- Do not write `default:` in a `switch` on `ItemAction`. Name every case, so that a new action has to be placed everywhere it matters.
- An action's command is a `Command` with a list of arguments. Never build shell text from something read from the disk or the network. Root is only reached through `Shell.runAsAdministrator`.
- Files go to the Trash. Permanent deletion is only for items already inside a Trash bin and for what needs root, which `RemovalGuard` limits to `permanentRoots` and app bundles. Add to that list only for something a scan really offers. The one other thing deleted for good is the Finder's files on an external drive (`.DS_Store`, `._name`, and old items in `.TemporaryItems`), whose Trash would stay on the drive: `ExternalDrives` names them, and `Executor` asks again, right before each one goes, whether its drive is still external and whether the file is still of that kind.
- Nothing outside the user's home folder is trashed, apart from apps in `/Applications`.
- Nothing is selected by default unless it is clearly safe to remove, and nothing runs without the user's review. The one exception is an Automations rule the user created and set to clean automatically, and those never use the administrator password or delete for good.
- Every result item has a `SafetyLevel`, which is `review` unless its engine passes `costsNothing`. Say so only for what its owner rebuilds by itself, or what nobody needs. What is deleted for good is never `safe`. Full Scan only ticks safe items, and an Automations rule cleans nothing else without a confirmation.
- Tests must never touch real user files. Use a temporary directory, as the existing tests do.
  Under a test run `Paths.home` is already an empty folder made for that run, so code that forgot to take a home folder reads nothing of yours. Still pass one, to put fixtures in it.
- A change that fixes something TidyMac removed, or could have removed, when it should not have, adds an entry to `docs/safety-notes.md`: what happened, what could be lost, what changed, the commit that introduced it, the pull request that fixed it and the tests that catch it. `SafetyNotesTests` checks that each of those tests still exists.
- Do not read or send personal data off the machine. There is no telemetry and no network access beyond what a feature explicitly needs, such as update checks.

## What not to include

- Code, binaries, images, icons or strings copied from other applications.
- Decompiled or disassembled output of third-party software.
- Anything you do not have the right to license under the [MIT license](LICENSE).

By contributing, you agree that your contribution is released under the same license.

## Releasing

1. Set the new version in the `VERSION` file and merge that to `main`.
2. Tag that commit and push the tag: `git tag v1.2.3 && git push origin v1.2.3`. The tag has to match `VERSION`.
3. The Release workflow runs the tests, then creates a draft release with the DMG, the ZIP, `tidymac-<version>.tar.gz` (the command line tool on its own, with its completions), `SHA256SUMS.txt`, `tidymac.rb` (the cask) and `tidymac-formula.rb`. Review it and publish it. The app's update check only sees published releases.
4. Publish it before touching the tap: both files point at the release's downloads. Copy `tidymac.rb` to `Casks/tidymac.rb` and `tidymac-formula.rb` to `Formula/tidymac.rb` in a repository named `homebrew-tap`, so that `brew install --cask manuelebeh/tap/tidymac` installs the app and `brew install manuelebeh/tap/tidymac` installs the tool alone.

A version with a suffix, such as `1.0.0-rc.1`, makes a pre-release: tag it `v1.0.0-rc.1`. The workflow marks the draft as a pre-release and not as the latest one. The app's update check ignores pre-releases, so people on a stable version are never offered a release candidate, and a release candidate is offered the final release once it is published. Skip step 4 for a pre-release, so that the Homebrew tap keeps pointing at the last stable version.

Running the workflow by hand from the Actions tab builds the same files as an artifact and publishes nothing. `Packaging/package.sh` does the same locally, into `dist/`.

Signing and notarization need a paid Apple Developer account and a Developer ID Application certificate. The workflow uses them once these secrets exist. Without them, the app and the tool are signed ad hoc, and people have to approve them by hand in System Settings. The tool is signed with the app's certificate and notarized inside the app: Apple registers each executable by its hash, so the copy in `tidymac-<version>.tar.gz` needs no submission of its own, and `package.sh` asks Gatekeeper about it once the app is notarized.

Create them as secrets of an environment named `release` (Settings › Environments), not as repository secrets, and limit that environment to tags matching `v*` so no other branch can reach them. Only a tag build uses them: running the workflow by hand always signs ad hoc. The tag build also attaches a build provenance attestation to the ZIP, the DMG and the tool's `tar.gz`, in a job of its own: the one that builds and runs the tests cannot write to the repository.

| Secret | Value |
| --- | --- |
| `DEVELOPER_ID_CERT_P12` | the certificate and its key exported as `.p12`, encoded with `base64` |
| `DEVELOPER_ID_CERT_PASSWORD` | the password of that `.p12` |
| `APPLE_ID` | the Apple ID of the developer account |
| `APPLE_TEAM_ID` | the team ID |
| `APPLE_APP_PASSWORD` | an app-specific password for that Apple ID |
