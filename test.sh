#!/bin/zsh
# Everything to check before a change is done: build, tests, translations, and no compiler warning in the app's sources.
# Says one line when all is well, and only what failed otherwise. Exits 0 only if every part passed.
#
#   ./test.sh            everything
#   ./test.sh <filter>   only the tests that match, as `swift test --filter`, and fails when none does
set -uo pipefail
cd "${0:a:h}"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0

plain() { sed -E $'s/\x1b\\[[0-9;]*m//g; s/\x1b\\]8;;[^\\\\]*\\\\//g' "$1"; }

# report <title> <log> <pattern>: the lines of the log that say what failed, or its end when none does.
report() {
    failed=1
    echo "FAILED: $1"
    plain "$2" | grep -E "$3" | sed "s#$PWD/##g" | awk '!seen[$0]++' | head -40 > "$work/lines"
    if [[ -s "$work/lines" ]]; then cat "$work/lines"; else plain "$2" | tail -20; fi
}

# How many tests ran. Without --parallel, each one says how it ended.
ran() { plain "$1" | grep -cE "^Test Case .* (passed|failed) \("; }

error='(^|[^a-z])error:'

if ! swift build --build-tests > "$work/build" 2>&1; then
    report build "$work/build" "$error"
    exit 1
fi

if (( $# )); then
    swift test --skip-build --filter "$1" > "$work/tests" 2>&1 || report tests "$work/tests" "$error"
    count=$(ran "$work/tests")
    if (( ! failed && count == 0 )); then echo "FAILED: no test matches '$1'"; failed=1; fi
    (( failed )) || echo "ok: $count tests"
    exit $failed
fi

# It compiles all of TidyCore and TidyMac again, so it also repeats their warnings, which `swift build` only says once.
Packaging/check-translations.sh > "$work/translations" 2>&1 &
translations=$!

swift test --skip-build --parallel > "$work/tests" 2>&1 || report tests "$work/tests" "$error"
# With --parallel each test is announced as "[12/619] Testing …".
count=$(plain "$work/tests" | grep -cE '^\[[0-9]+/[0-9]+\] Testing ')
if (( ! failed && count == 0 )); then echo "FAILED: no test ran"; failed=1; fi

wait $translations || report translations "$work/translations" "$error|^[A-Za-z-]+\.lproj:"
if plain "$work/translations" | grep -qE '^[^ ]+\.swift:[0-9]+:[0-9]+: warning:'; then
    report "compiler warnings" "$work/translations" '^[^ ]+\.swift:[0-9]+:[0-9]+: warning:'
fi

(( failed )) || echo "ok: $count tests, $(plain "$work/translations" | tail -1)"
exit $failed
