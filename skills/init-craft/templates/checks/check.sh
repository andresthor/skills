#!/bin/bash
# Fast checks a change must pass before it's done: seconds to a couple of minutes. The full suite stays in the PR gate.
# Runs every check, then lists what failed and exits 1 if anything did.
cd "$(git rev-parse --show-toplevel)" || exit 1

failed=()
run() {
  echo "== $*"
  "$@" || failed+=("$*")
}

# Test files changed on this branch, staged, unstaged or untracked.
base=$(git merge-base HEAD origin/HEAD 2>/dev/null || git merge-base HEAD origin/main 2>/dev/null || git rev-parse HEAD)
touched_tests() {
  { git diff --name-only "$base"; git ls-files -o --exclude-standard; } | sort -u |
    grep -E "$1" | while IFS= read -r f; do [ -f "$f" ] && printf '%s\n' "$f"; done
}

# <!-- fill: the repo's own commands, fastest first, in place of these npm examples -->
run npm run -s typecheck
run npm run -s lint
tests=()
while IFS= read -r f; do tests+=("$f"); done < <(touched_tests '\.test\.(ts|js)$')
if [ ${#tests[@]} -gt 0 ]; then
  run node --test --test-concurrency=2 "${tests[@]}"
fi

if [ ${#failed[@]} -gt 0 ]; then
  echo
  echo "Failed:"
  printf '  %s\n' "${failed[@]}"
  exit 1
fi
echo "All checks pass."
