# Working on TidyMac

TidyMac deletes files on other people's Macs. Before touching `Executor`, `RemovalGuard`, an engine, `Uninstaller`,
`Automations` or `Sources/TidyCLI`, read "Safety rules" in `CONTRIBUTING.md`. The decisions behind them are in `docs/adr/`.

## Commands

| To | Run |
| --- | --- |
| build | `swift build` |
| check everything, about 30 s | `./test.sh` |
| run one test | `./test.sh TidyCoreTests.SourceBansTests/testNoSwitchOnAnItemActionHasADefault` |
| build the app | `./bundle.sh` |
| draw a screen to a file, without opening the app | `build/TidyMac.app/Contents/MacOS/TidyMac --snapshot-main out.png activity still --demo` |

No environment variable is needed to build or test.

## Traps

- `swift test --filter` exits 0 when nothing matches, and its last line counts the other test bundle. `./test.sh <filter>`
  fails when no test ran.
- `./test.sh` runs the tests with the home folder read-only. A test that fails with "Operation not permitted" writes where
  it should not: give it a temporary folder.
- The files listed in `.agents/hooks/common.py` hold the checks and are read-only in the sandbox. If a branch switch
  leaves one at its old content, say so: the person runs `git checkout -- <file>`.
- In a sandbox, `swift build` needs
  `CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache" swift build --disable-sandbox`, and four tests fail because
  `osascript`, `launchctl`, the network list and Vision are blocked. Ask to run `./test.sh` outside it. Do not change
  the tests.
- The package builds in the Swift 6 language mode. CI also builds it with older compilers than the newest, which can
  refuse what a newer one accepts: a change is not done until both CI images pass.
- `docs/agents/SKILL.md` and `llms.txt` are for agents that use the `tidymac` tool, not for work on this code.
- Never try a removal on the real Mac. `tidymac` has `--dry-run`, and tests take a temporary home folder.
- An ad hoc build loses Full Disk Access each time it replaces an installed app. Pass a stable `SIGN_ID` to `bundle.sh`
  for a build someone will install.

## Releases

- A tag `v*` starts a release, and the Homebrew tap is updated by hand after it. Both are for the maintainer.
- Releases are not notarized yet. Do not write that they are.

## Done means

- `./test.sh` passes and its output is shown, not summed up. `./bundle.sh` builds.
- An existing test was not changed to make it pass. If one looks wrong, say so.
- A fix for something removed by mistake has its entry in `docs/safety-notes.md`. It needs the pull request's number, so
  complete it once that is open.
- What was not tested is said.
