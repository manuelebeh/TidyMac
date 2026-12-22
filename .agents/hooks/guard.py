#!/usr/bin/python3 -I
"""Before a tool runs: refuses the commands nobody may run here, and edits of the files that hold the checks.

Reads the hook's JSON on standard input. Exit 2 refuses, with the reason on standard error. It reads commands the way a
shell would, but a script can always hide one: this stops mistakes, not someone who wants to get around it.
"""
import json
import os
import re
import shlex
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
from common import ROOT, attribution, git, protected_files  # noqa: E402

TEMPORARY = ["/private/tmp", "/private/var/folders"]
INTERPRETERS = re.compile(r"(python|ruby|node|perl|osascript)[\d.]*$")
WRITING = re.compile(r"write|open\([^)]*['\"][wax]|unlink|remove|rename|replace|rmtree|copy|move|truncate|chmod", re.I)
SHELLS = {"sh", "bash", "zsh", "dash"}
WRAPPERS = {"env", "command", "exec", "nohup", "time", "builtin", "nice", "caffeinate", "xargs", "then", "do", "else", "if", "!", "{"}
HEREDOC = re.compile(r"(?<!<)<<(?!<)-?[ \t]*(['\"]?)(\w+)\1([^\n]*)\n((?:.*?\n)?)[ \t]*\2(?=[ \t]*(?:\n|\)|$))", re.S)


def refuse(reason):
    print(reason, file=sys.stderr)
    sys.exit(2)


def without_heredocs(text):
    """The text with each here-document replaced by a mark, and their bodies."""
    bodies = []
    while True:
        found = HEREDOC.search(text)
        if not found:
            return text, bodies
        bodies.append(found.group(4))
        text = text[:found.start()] + f" __HEREDOC_{len(bodies) - 1}__ {found.group(3)}" + text[found.end():]


def expand(token, bodies):
    return re.sub(r"__HEREDOC_(\d+)__", lambda m: bodies[int(m.group(1))] if int(m.group(1)) < len(bodies) else "", token)


def commands(text, depth=0):
    """Every simple command of `text`, as (arguments, files it writes by redirection, bodies of its here-documents)."""
    if depth > 5:
        return
    text, bodies = without_heredocs(text)
    for inner in re.findall(r"\$\(((?:[^()]|\([^()]*\))*)\)", text) + re.findall(r"`([^`]*)`", text):
        yield from commands(expand(inner, []), depth + 1)
    lexer = shlex.shlex(text.replace("\\\n", " ").replace("\n", " ; "), posix=True, punctuation_chars="();<>|&")
    lexer.whitespace_split, lexer.commenters = True, ""
    try:
        tokens = list(lexer)
    except ValueError:
        tokens = text.split()
    args, writes, target = [], [], None
    for token in tokens + [";"]:
        if token and all(c in "();<>|&" for c in token):
            if "<" in token or ">" in token:
                target = ">" in token and "&" != token[-1]
                continue
            if args or writes:
                yield from unwrapped(args, writes, bodies, depth)
            args, writes, target = [], [], None
        elif target is not None:
            if target:
                writes.append(token)
            target = None
        else:
            args.append(token)


def unwrapped(args, writes, bodies, depth):
    while args and (re.match(r"\w+=", args[0]) or os.path.basename(args[0]) in WRAPPERS):
        wrapper = os.path.basename(args[0])
        args = args[1:]
        while wrapper in WRAPPERS and args and args[0].startswith("-"):
            args = args[1:]
    yield args, writes, bodies
    if not args:
        return
    name = os.path.basename(args[0])
    if name in SHELLS:
        for i, arg in enumerate(args[1:], 1):
            if re.fullmatch(r"-[a-z]*c[a-z]*", arg) and i + 1 < len(args):
                yield from commands(expand(args[i + 1], bodies), depth + 1)
                break
            if not arg.startswith("-"):
                yield from commands(expand(arg, bodies) if "__HEREDOC_" in arg else shlex.quote(arg), depth + 1)
                break
    elif name == "eval":
        yield from commands(expand(" ".join(args[1:]), bodies), depth + 1)


def check_git(args, bodies, cwd):
    i = 1
    while i < len(args) and args[i].startswith("-"):
        if args[i] == "-C" and i + 1 < len(args):
            cwd = os.path.join(cwd, os.path.expanduser(args[i + 1]))
        i += 2 if args[i] in ("-C", "-c", "--git-dir", "--work-tree") else 1
    if i >= len(args):
        return
    verb, rest = args[i], args[i + 1:]
    names = [a for a in rest if not a.startswith("-")]

    def short(letter):
        return any(re.fullmatch(rf"-[a-zA-Z]*{letter}[a-zA-Z]*", a) for a in rest)

    def changed():
        return [line for line in git("status", "--porcelain", cwd=cwd).splitlines() if not line.startswith("??")]

    if verb == "push":
        if any(a.startswith("--force") or a == "--mirror" or a.startswith("+") for a in rest) or short("f"):
            refuse("No force push here. Add a commit, or ask the person to do it.")
        if any(a in ("--tags", "--follow-tags") for a in rest) or "tag" in names \
                or any(re.match(r"(.*:)?(refs/tags/|v\d)", a) for a in names[1:]):
            refuse("A pushed v* tag starts a release. Releases are for the person: give them the command.")
        check_message(" ".join(names[1:] + [git("branch", "--show-current", cwd=cwd)]), "the name of a pushed branch")
    elif verb == "commit":
        if "--no-verify" in rest or any(re.fullmatch(r"-[aqsve]*n[aqsve]*m?", a) for a in rest):
            refuse("Commits go through the check of their message: leave --no-verify out.")
        check_message(message_of(rest, bodies, cwd))
        check_committed(rest, cwd)
    elif verb in ("checkout", "switch", "branch") and names:
        if verb == "branch" or short("b") or short("B") or short("c") or short("C"):
            check_message(names[0], "the name of a branch")
        if verb == "checkout" and "." in names and changed():
            refuse("This would lose uncommitted changes. Commit or stash them first, or name the files.")
    elif verb == "restore" and "." in names and "--staged" not in rest and changed():
        refuse("This would lose uncommitted changes. Commit or stash them first, or name the files.")
    elif verb == "reset" and "--hard" in rest and changed():
        refuse("This would lose uncommitted changes. Commit or stash them first.")
    elif verb == "clean" and not short("n") and "--dry-run" not in rest:
        if short("x") or short("X"):
            refuse("This deletes files git ignores, local settings among them. Remove .build by name instead.")
        if "??" in git("status", "--porcelain", cwd=cwd):
            refuse("These files are in no commit, so nothing can bring them back. Remove the ones you made, by name.")
    elif verb == "stash" and names[:1] and names[0] in ("drop", "clear"):
        refuse("A dropped stash is hard to get back. Leave it, and tell the person.")


def check_committed(rest, cwd):
    """A commit that changes a file holding the checks. The sandbox keeps an agent from writing one, but not from
    committing one that a branch switch could not update, nor one staged with git's own plumbing."""
    top = git("rev-parse", "--show-toplevel", cwd=cwd)
    changed = git("diff", "--cached", "--name-only", cwd=cwd).splitlines()
    if "--all" in rest or any(re.fullmatch(r"-[a-zA-Z]*a[a-zA-Z]*", a) for a in rest) or "--" in rest or "-o" in rest:
        changed += git("diff", "--name-only", cwd=cwd).splitlines()
    for path in changed:
        name = protected(path, top)
        if name:
            refuse(f"This commit changes {name}, which holds the checks. If a branch switch left it behind, say so and let "
                   f"the person run: git checkout -- {path}")


def check_recursive(targets, cwd):
    """A recursive removal stays inside the project or a temporary folder."""
    if not targets:
        refuse("Name what to remove: a recursive removal of whatever comes through a pipe is not checked.")
    for target in targets:
        if re.search(r"[$`]", target):
            refuse(f"Write the path in full: {target} cannot be checked, and an empty variable would remove far more.")
        fixed = re.split(r"[*?\[]", target)[0]
        path = os.path.realpath(os.path.join(cwd, os.path.expanduser(fixed)))
        inside = [r for r in [ROOT] + TEMPORARY if path.startswith(r + os.sep)]
        if not inside or path == os.path.join(ROOT, ".git") or path.startswith(os.path.join(ROOT, ".git") + os.sep):
            refuse(f"{target} is outside the project and the temporary folders. Ask the person to remove it.")


def message_of(args, bodies, cwd):
    """The text a commit or a pull request would carry, with the files it is read from."""
    text = [expand(a, bodies) for a in args]
    for flag, value in zip(args, args[1:] + [""]):
        if flag in ("-F", "--file", "--body-file") and value and "__HEREDOC_" not in value:
            try:
                with open(os.path.join(cwd, value), encoding="utf-8", errors="replace") as file:
                    text.append(file.read())
            except OSError:
                pass
    return "\n".join(text)


def check_message(text, where="a commit or a pull request"):
    word = attribution(text)
    if word:
        refuse(f"\"{word}\" may not appear in {where}: no attribution to a tool.")


def protected(path, cwd):
    path = os.path.realpath(os.path.join(cwd, os.path.expanduser(path)))
    return next((p for p in protected_files()
                 if path == os.path.join(ROOT, p) or path.startswith(os.path.join(ROOT, p) + os.sep)), None)


def check_write(paths, cwd):
    for path in paths:
        name = protected(path, cwd)
        if name:
            refuse(f"{name} holds the checks, so an agent does not change it. Say what should change and why, and let the person do it.")


def check_script(args, bodies, cwd):
    """An interpreter given a program that names a protected file and writes something."""
    program = [expand(a, bodies) for a in args[1:]] + bodies
    for name in args[1:]:
        path = os.path.join(cwd, os.path.expanduser(name))
        if os.path.isfile(path) and os.path.getsize(path) < 200_000:
            with open(path, encoding="utf-8", errors="replace") as file:
                program.append(file.read())
            break
    text = "\n".join(program)
    if WRITING.search(text):
        for name in protected_files():
            if re.search(rf"(?<![\w-]){re.escape(name)}(?![\w-])", text):
                refuse(f"This program names {name}, which holds the checks, and writes files. An agent does not change it.")


def check_command(text, cwd):
    for args, writes, bodies in commands(text):
        check_write(writes, cwd)
        if not args:
            continue
        name, rest = os.path.basename(args[0]), args[1:]
        if name == "cd" and rest:
            cwd = os.path.join(cwd, os.path.expanduser(rest[0]))
        if INTERPRETERS.match(name):
            check_script(args, bodies, cwd)
        if name == "rm" and any(a == "--recursive" or re.fullmatch(r"-[a-zA-Z]*[rR][a-zA-Z]*", a) for a in rest):
            check_recursive([a for a in rest if not a.startswith("-")], cwd)
        if name == "find" and ("-delete" in rest or "rm" in rest):
            check_recursive(rest[:next(i for i, a in enumerate(rest) if a.startswith("-"))] or ["."], cwd)
        if name == "sudo":
            refuse("Nothing here needs root. Give the command to the person.")
        if name == "take-screenshots.sh":
            refuse("This quits the installed app, changes its settings and captures real data. Ask the person to run it.")
        if name == "git":
            check_git(args, bodies, cwd)
        if name == "gh":
            if rest[:1] == ["release"] and rest[1:2] and rest[1] in ("create", "edit", "upload", "delete"):
                refuse("Releases are published by the person.")
            sends = {"pr": ("create", "edit", "comment", "merge", "review"), "issue": ("create", "edit", "comment", "close")}
            if rest[1:2] and rest[1] in sends.get(rest[0], ()) \
                    or rest[:1] == ["api"] and any(re.match(r"-f|-F|--field|--raw-field|--input", a) for a in rest):
                check_message(message_of(rest, bodies, cwd))
        tool = next((i for i, a in enumerate(args) if os.path.basename(a) in ("tidymac", "tidymac-cli")), None)
        if tool is not None and (tool == 0 or name == "swift"):
            asked = args[tool + 1:]
            if "--yes" in asked:
                refuse("With --yes, tidymac moves real files of this Mac. Use --dry-run, or a test with a temporary home folder.")
            if asked[:2] == ["maintenance", "run"]:
                refuse("This opens the administrator password window. Ask the person to run it.")
        if name in ("tee", "cp", "mv", "rm", "truncate", "ln", "chmod") \
                or (name in ("sed", "perl") and any(re.match(r"-[a-zA-Z0-9]*i", a) for a in rest)):
            files = [a for a in rest if not a.startswith("-")]
            check_write(files[-1:] if name in ("cp", "ln") else files, cwd)


def main():
    event = json.load(sys.stdin)
    given = event.get("tool_input") or {}
    cwd = event.get("cwd") or ROOT
    tool = event.get("tool_name", "")
    if tool == "Bash":
        check_command(given.get("command", ""), cwd)
    elif tool == "apply_patch":
        check_write(re.findall(r"^\*\*\* (?:(?:Add|Update|Delete) File|Move to): (.+)$", given.get("command", ""), re.M), cwd)
    else:
        check_write([given[k] for k in ("file_path", "notebook_path") if given.get(k)], cwd)


try:
    main()
except SystemExit:
    raise
except Exception as error:
    # Refusing on a fault is safer than letting everything through without anyone knowing.
    refuse(f"guard.py failed ({error!r}): tell the person.")
