#!/bin/bash
# Claude Code Stop hook. In a delegated session (HQ_DELEGATED=1) it runs scripts/check.sh and sends the
# agent back (exit 2, failures on stderr) until the checks pass, at most 3 tries in a row. It also logs a
# delegated session that ends its turn without having reported. Any other session: exit 0, no work.
# HQ_DELEGATED, HQ_STOP_LOG and HQ_REPORT_TO belong to whatever launches delegated agents.
[ "${HQ_DELEGATED:-}" = 1 ] || exit 0

max_tries=3
log=${HQ_STOP_LOG:-${XDG_STATE_HOME:-$HOME/.local/state}/agent-stops.log}
here=$(cd "$(dirname "$0")" && pwd)
input=$(cat)

{ IFS= read -r session; IFS= read -r transcript; IFS= read -r cwd; IFS= read -r resumed; } < <(printf '%s' "$input" | node -e '
let s = "";
process.stdin.on("data", (d) => (s += d)).on("end", () => {
  let j = {};
  try { j = JSON.parse(s); } catch {}
  for (const k of ["session_id", "transcript_path", "cwd"]) console.log(typeof j[k] === "string" ? j[k].replace(/\n/g, "") : "");
  console.log(j.stop_hook_active === true ? "yes" : "no");
});')
session=$(printf '%s' "$session" | tr -cd 'A-Za-z0-9_-')

# The checks run in the tree the session works in, which may be a worktree of this repo.
top=$(git -C "${cwd:-${CLAUDE_PROJECT_DIR:-$PWD}}" rev-parse --show-toplevel 2>/dev/null) || exit 0
cd "$top" || exit 0

note() {
  mkdir -p "$(dirname "$log")" 2>/dev/null
  printf '%s %s session=%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$top" "${session:-?}" "$1" >>"$log" 2>/dev/null
}

report_check() {
  [ -n "$transcript" ] && [ -f "$transcript" ] || return 0
  node "$here/reported.mjs" "$transcript" "${HQ_REPORT_TO:-}" && return 0
  note "ended without a report to ${HQ_REPORT_TO:-its orchestrator}"
}

if [ ! -f scripts/check.sh ]; then
  report_check
  exit 0
fi

# Without a session id there is no counter of its own to keep.
[ -n "$session" ] || { note "skipped scripts/check.sh: no session id in the hook input"; report_check; exit 0; }

# Per user: without a writable counter the 3-try cap can't hold, so the session may stop.
state=${TMPDIR:-/tmp}/check-on-stop-$(id -u)
if ! mkdir -p "$state" 2>/dev/null || [ ! -w "$state" ] || [ ! -O "$state" ]; then
  note "skipped scripts/check.sh: no private state dir at $state"
  report_check
  exit 0
fi
tries_file=$state/$session.tries
pass_file=$state/$session.passed
# A stop that isn't a send-back starts a fresh count of 3.
[ "$resumed" = yes ] || rm -f "$tries_file"

tree() { { git rev-parse HEAD; git diff HEAD; git ls-files -z -o --exclude-standard | xargs -0 cksum --; } 2>/dev/null | cksum; }

# Same tree as the last passing run: nothing to check again.
if [ -f "$pass_file" ] && [ "$(cat "$pass_file")" = "$(tree)" ]; then
  report_check
  exit 0
fi

if command -v heavy >/dev/null 2>&1; then runner=heavy; else runner="nice -n 10"; fi
out=$($runner bash scripts/check.sh 2>&1)
status=$?

if [ "$status" -eq 0 ]; then
  # Taken after the run, so a check that writes files (a formatter, a build) still matches next time.
  tree >"$pass_file"
  rm -f "$tries_file"
  report_check
  exit 0
fi

tries=$(( $(cat "$tries_file" 2>/dev/null || echo 0) + 1 ))
if [ "$tries" -ge "$max_tries" ]; then
  rm -f "$tries_file"
  echo "scripts/check.sh still fails after $max_tries tries; letting the session stop." >&2
  note "ended with scripts/check.sh failing after $max_tries tries"
  report_check
  exit 0
fi
echo "$tries" >"$tries_file" 2>/dev/null || exit 0

printf '%s\n' "$out" | tail -n 60 >&2
echo "scripts/check.sh failed (try $tries of $max_tries). Fix what it reports, then finish your turn." >&2
exit 2
