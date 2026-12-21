---
name: tidymac-change
description: Make a change to TidyMac's code, from reading to a reviewed branch. Use for a fix, a feature or a refactor in this repository. Not for a question, a typo or a change of docs alone.
---

# Making a change

## 1. Explore, without editing

- Find the code that decides the behavior, and the tests that describe it.
- Find the closest thing already done here, and follow it.
- For a bug, reproduce it with a test that fails before going further. If you cannot, say so.
- If it touches a removal, read "Safety rules" in `CONTRIBUTING.md`, and search `docs/safety-notes.md` for a past mistake of
  the same kind.

## 2. Plan

Write a few lines: what changes, in which files, what could go wrong, and criteria that can be checked ("a folder written to
yesterday is not listed", not "leftovers work better").

Wait for the person's agreement when the change adds or widens a removal, changes what is ticked by default, reaches root or
the network, or has several reasonable designs. Otherwise go on.

## 3. Implement

- Put the rule in `TidyCore`, as a function a test can call with a temporary folder.
- One subject per branch. Leave what you notice on the way for a later change, and mention it.
- Use `./test.sh <filter>` while working.

## 4. Verify

- Run `./test.sh`, then `./bundle.sh`.
- For a change on screen, draw it with `--snapshot-main` (see `AGENTS.md`) and look at the image.
- Have the diff reviewed by someone who did not write it: `tidymac-review`, in a separate read-only context.
- Go through the criteria of the plan one by one, each with its proof: a test's name, a command and its output, an image.
- Say what was not verified.

Then fill in the pull request template. Push and open it only when the person asks.
