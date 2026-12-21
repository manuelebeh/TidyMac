"""What the hooks share: where the project is, and which files hold its checks."""
import os
import re
import subprocess

ROOT = os.path.realpath(os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", ".."))
PROTECTED = [
    "test.sh", ".agents/hooks", ".claude/settings.json", ".claude/settings.local.json", ".codex",
    "Packaging/check-translations.sh", "Packaging/check-translations.swift",
    "Tests/TidyCoreTests/SourceBansTests.swift", "Tests/TidyCoreTests/TestIsolationTests.swift",
    # They run outside any sandbox: the build of the app, and the tests of a real launch agent.
    "bundle.sh", "Tests/TidyCoreTests/LaunchItemRemovalTests.swift",
]


def git(*args, cwd=ROOT):
    return subprocess.run(["/usr/bin/git", "-C", cwd, *args], capture_output=True, text=True).stdout.strip()


def local_list(name):
    """The lines of `.git/info/<name>`: what the person adds on this Mac, without putting it in the repository."""
    folder = git("rev-parse", "--path-format=absolute", "--git-common-dir")
    try:
        with open(os.path.join(folder, "info", name), encoding="utf-8") as file:
            return [line.strip() for line in file if line.strip() and not line.startswith("#")]
    except OSError:
        return []


def protected_files():
    return PROTECTED + local_list("protected-files")


def forbidden_word(text):
    """The first word of `forbidden-words`, one regular expression per line, that `text` contains."""
    for word in local_list("forbidden-words"):
        found = re.search(word, text, re.I)
        if found:
            return found.group(0)
    return None
