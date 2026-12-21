# 1. Every removal goes through Executor, to the Trash

Status: accepted. In place since 2026-10-27, tightened on 2026-11-06 (`788b4d3`).

## Context

Scans, the Uninstaller, Automations and the `tidymac` tool all offer things to remove. What they found can be out of date
by the time someone confirms: a file written since, an app opened, a link that now leads elsewhere.

## Decision

- An engine never removes anything. It describes an `ItemAction`, and `Executor` runs it.
- `RemovalGuard` has the last word, on the path as written and on the path it really leads to.
- Files go to the Trash. Permanent deletion is limited to what is already in a Trash and to `permanentRoots`.

## Consequences

- A new kind of removal is a new case of `ItemAction`, placed by name in every `switch`.
- The few files that remove something of their own are listed, with the reason, in `SourceBansTests`, which fails for any
  other.
- Moving a file to the Trash frees no space until it is emptied, so the figures shown keep the two apart.
