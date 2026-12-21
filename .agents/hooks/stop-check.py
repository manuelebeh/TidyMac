#!/usr/bin/python3 -I
"""When the agent stops: runs ./test.sh if a file changed since it last passed, and sends the agent back when it fails.

It never loops. An agent already sent back once stops freely (`stop_hook_active`), and after MAX_BLOCKS failures in a row,
over several turns, it only tells the person.
"""
import hashlib
import json
import os
import subprocess
import sys

MAX_BLOCKS = 3
ROOT = os.path.realpath(os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", ".."))


def git(*args):
    return subprocess.run(["/usr/bin/git", "-C", ROOT, *args], capture_output=True, check=True).stdout


def fingerprint():
    """The content of every file of the project, but for images and what git ignores."""
    whole = hashlib.sha256()
    for name in sorted(set(git("ls-files", "-z", "-c", "-o", "--exclude-standard").split(b"\0"))):
        path = os.path.join(os.fsencode(ROOT), name)
        if name and not name.endswith((b".png", b".icns")) and os.path.isfile(path):
            with open(path, "rb") as file:
                whole.update(name + b"\0" + hashlib.sha256(file.read()).digest())
    return whole.hexdigest()


def tell(message):
    print(json.dumps({"systemMessage": message}))
    sys.exit(0)


if json.load(sys.stdin).get("stop_hook_active"):
    tell("The checks failed before this last attempt and were not run again: run ./test.sh to know.")

state_file = os.path.join(git("rev-parse", "--absolute-git-dir").decode().strip(), "stop-check.json")
try:
    with open(state_file) as file:
        state = json.load(file)
except (OSError, ValueError):
    state = {}

now = fingerprint()
if state.get("passed") == now:
    sys.exit(0)
if state.get("blocks", 0) >= MAX_BLOCKS and state.get("failed") == now:
    tell("./test.sh still fails on these files. Not run again until one changes.")

run = subprocess.run([os.path.join(ROOT, "test.sh")], capture_output=True, text=True)
if run.returncode == 0:
    state = {"passed": now}
else:
    state = {"passed": state.get("passed"), "failed": now, "blocks": state.get("blocks", 0) + 1}
with open(state_file, "w") as file:
    json.dump(state, file)
if run.returncode == 0:
    sys.exit(0)

output = (run.stdout + run.stderr).strip()[-6000:]
if state["blocks"] > MAX_BLOCKS:
    tell(f"./test.sh failed {state['blocks']} times in a row, so the agent was let go:\n{output}")
print(f"./test.sh fails. Fix the cause, not the test, or say why it cannot be fixed:\n{output}", file=sys.stderr)
sys.exit(2)
