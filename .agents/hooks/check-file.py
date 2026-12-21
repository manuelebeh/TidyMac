#!/usr/bin/python3 -I
"""After an edit: says at once when the file no longer parses. Exit 2 sends the error back to the agent."""
import json
import os
import re
import subprocess
import sys

PARSERS = {
    ".swift": ["/usr/bin/xcrun", "swiftc", "-frontend", "-parse"],
    ".sh": ["/bin/zsh", "-n"],
    ".json": ["/usr/bin/jq", "empty"],
    ".strings": ["/usr/bin/plutil", "-lint", "-s"],
    ".stringsdict": ["/usr/bin/plutil", "-lint", "-s"],
    ".plist": ["/usr/bin/plutil", "-lint", "-s"],
}

event = json.load(sys.stdin)
given = event.get("tool_input") or {}
paths = re.findall(r"^\*\*\* (?:(?:Add|Update) File|Move to): (.+)$", given.get("command", ""), re.M) \
    if event.get("tool_name") == "apply_patch" else [given.get("file_path", "")]
problems = []
for path in paths:
    path = os.path.join(event.get("cwd") or ".", path)
    parser = PARSERS.get(os.path.splitext(path)[1])
    if parser and os.path.isfile(path):
        run = subprocess.run(parser + [path], capture_output=True, text=True, timeout=30)
        if run.returncode:
            problems.append((run.stderr + run.stdout).strip()[:3000])
if problems:
    print("\n".join(problems), file=sys.stderr)
    sys.exit(2)
