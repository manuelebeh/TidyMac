## Why

## What changed

## Testing

- [ ] `swift test`
- [ ] `Packaging/check-translations.sh` (if text on screen changed)
- [ ] `./bundle.sh` builds
- [ ] Anything that removes files or runs commands goes through `Executor`, and tests use a temporary directory (see CONTRIBUTING.md › Safety rules)

## If it touches `Executor`, `RemovalGuard`, `CleanupEngine`, `Uninstaller`, `Automations` or `Sources/TidyCLI`

- [ ] Tests cover the level each item resolves to: what is ticked by default, what an Automations rule takes without a confirmation, and what `tidymac clean` takes
- [ ] What was found is read again right before it is removed (identity, open apps, processes), and what changed is left alone
- [ ] The screen and `--json` say whether an item goes to the Trash or is deleted for good, and nothing deleted for good is `safe`
- [ ] A new `ItemAction` is handled in every `switch` by name, with no `default:`
- [ ] The tests ran in a temporary home folder, and the real try, with a throwaway file, is described under Testing
- [ ] A fix for something removed by mistake adds its entry to `docs/safety-notes.md`, with the tests that catch it

Not tested:
