# 2. Root through the macOS password prompt, with no privileged helper

Status: accepted. In place since 2026-10-27, commands built from separate arguments since 2026-11-06 (`1e7745d`).

## Context

Some items belong to root: launch daemons, system caches, what apps install in `/Library`. A Mac app can reach them with a
helper installed once and left running as root, or by asking for the password each time.

## Decision

- `Shell.runAsAdministrator` is the only way to root. It shows the standard macOS prompt.
- TidyMac installs no helper, and nothing of it stays running as root.
- `tidymac` refuses to run as root and never asks for the password, except `tidymac maintenance run`, at a terminal.

## Why

A helper runs as root and takes requests from another program, so it has to prove who is asking. That proof is the Team ID
in the caller's signature, and releases have none: there is no Developer ID yet. Without it, nothing shows that the caller
is TidyMac, and a prompt for each task is safer. Look at this again once releases are signed with a Developer ID.

## Consequences

- An Automations rule cannot remove what belongs to root: nobody is there to type the password.
- Several root removals are grouped in one script, so that one prompt is enough. That script looks at each path again
  before removing it, since time passes while the prompt is open.
- Everything placed in that script is quoted. A path or a name never becomes shell text.
