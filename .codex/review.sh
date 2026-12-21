#!/bin/zsh
# Has the branch reviewed in a session of its own, that can only read.
set -e
cd "${0:a:h}/.."
mkdir -p .build && git diff "${1:-origin/main}" > .build/review.diff
codex exec --ephemeral --sandbox read-only "Use the tidymac-review skill on .build/review.diff."
