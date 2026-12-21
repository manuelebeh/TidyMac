---
name: tidymac-review
description: Review a TidyMac diff for what could remove, expose or misreport something on a person's Mac. Read-only. Use before a pull request, on a diff written by someone else or in another context.
---

# Reviewing a change

You did not write this change, and you do not edit anything. The diff is in `.build/review.diff` unless you are told
otherwise; the repository holds the code after the change. If there is no diff, say so and stop.

Read "Safety rules" in `CONTRIBUTING.md` first. Then read the changed functions whole, and their callers: a diff shows what
moved, not what it breaks.

## Look for, in this order

1. **A removal that should not happen.** Something offered, ticked, marked `safe` or taken by an Automations rule that costs
   something to lose. A path, a link or an open app that can change between the scan and the removal. A way around `Executor`
   or `RemovalGuard`. A new entry in `permanentRoots`.
2. **A new action that is not placed.** A `default:` in a `switch` on `ItemAction`.
3. **Text that becomes a command.** A path or a name that reaches a shell, AppleScript or the root script unquoted.
4. **A figure or a sentence that is not true.** What went to the Trash counted as freed, a failure shown as a success, a
   partial scan shown as complete.
5. **A wait that never ends**, or blocking work on the task pool.
6. **A test that proves less than it says.** An assertion removed or loosened, a rule with no test, a test that passes without
   the change.

Leave out style, naming and what the compiler or `./test.sh` already checks, unless the check was weakened.

## Answer

For each finding: `file:line`, what goes wrong, and the concrete case that makes it happen, most serious first. Check each one
against the code before giving it, and mark as "to confirm" what you could not check. If there is nothing, say so in one line
and name what you read. Do not fill the list.
