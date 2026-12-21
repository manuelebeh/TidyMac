#!/usr/bin/python3 -I
"""When the agent stops: runs ./test.sh if a file changed since it last passed, and sends the agent back when it fails.

It never loops. An agent already sent back once stops freely (`stop_hook_active`), and so does one that failed MAX_BLOCKS
times in a row over several turns. The person is then told what still fails, and also when a file that holds the checks
changed, whoever changed it.
"""
import hashlib
import json
import os
import subprocess
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
from common import ROOT, git, protected_files  # noqa: E402

MAX_BLOCKS = 3
STATE = os.path.join(git("rev-parse", "--absolute-git-dir"), "stop-check.json")


def digest(path):
    with open(path, "rb") as file:
        return hashlib.sha256(file.read()).hexdigest()


def fingerprint():
    """The content of every file of the project, but for images and what git ignores."""
    names = sorted(set(git("ls-files", "-z", "-c", "-o", "--exclude-standard").split("\0")))
    files = [n for n in names if n and not n.endswith((".png", ".icns")) and os.path.isfile(os.path.join(ROOT, n))]
    return hashlib.sha256("\n".join(f"{n} {digest(os.path.join(ROOT, n))}" for n in files).encode()).hexdigest()


def checks():
    """Each file that holds the checks, with its content."""
    found = {}
    for name in protected_files():
        path = os.path.join(ROOT, name)
        for folder, _, files in os.walk(path) if os.path.isdir(path) else [(os.path.dirname(path), [], [os.path.basename(path)])]:
            for file in files:
                whole = os.path.join(folder, file)
                if os.path.isfile(whole) and "__pycache__" not in whole:
                    found[os.path.relpath(whole, ROOT)] = digest(whole)
    return found


def leave(state, *messages):
    """Lets the agent stop, and tells the person what they should know."""
    now, before = checks(), state.get("checks")
    changed = sorted(n for n in now.keys() | (before or {}).keys() if now.get(n) != (before or {}).get(n))
    if before is not None and changed:
        messages += ("Files that hold the checks changed since the last stop: " + ", ".join(changed) + ".",)
    state["checks"] = now
    save(state)
    if any(messages):
        print(json.dumps({"systemMessage": "\n".join(m for m in messages if m)}))
    sys.exit(0)


def save(state):
    with open(STATE, "w") as file:
        json.dump(state, file)


sent_back = json.load(sys.stdin).get("stop_hook_active")
try:
    with open(STATE) as file:
        state = json.load(file)
except (OSError, ValueError):
    state = {}

now = fingerprint()
if state.get("passed") == now:
    leave(state)
if state.get("failed") == now and (sent_back or state.get("blocks", 0) >= MAX_BLOCKS):
    leave(state, "The agent stopped, and ./test.sh still fails:\n" + state.get("output", ""))

run = subprocess.run([os.path.join(ROOT, "test.sh")], capture_output=True, text=True)
if run.returncode == 0:
    leave({"passed": now, "checks": state.get("checks")})

output = (run.stdout + run.stderr).strip()[-6000:]
state.update(failed=now, blocks=state.get("blocks", 0) + 1, output=output)
if sent_back or state["blocks"] > MAX_BLOCKS:
    leave(state, "The agent stopped, and ./test.sh still fails:\n" + output)
save(state)
print(f"./test.sh fails. Fix the cause, not the test, or say why it cannot be fixed:\n{output}", file=sys.stderr)
sys.exit(2)
