#!/bin/bash
# Claude Code Stop hook. In a delegated session (HQ_DELEGATED=1) it runs scripts/check.sh and sends the
# agent back (exit 2, failures on stderr) until the checks pass, at most 3 tries per session. It skips the
# checks when the session changed nothing since it started (`--start`, run from SessionStart, records the
# tree) or when HQ_NO_CHECK=1 (review and research agents). It also logs, once per session, a delegated
# session that ends its turn without having reported while none of its background tasks still runs.
# Any other session: exit 0, no work.
# HQ_DELEGATED, HQ_NO_CHECK, HQ_STOP_LOG and HQ_REPORT_TO belong to whatever launches delegated agents.
[ "${HQ_DELEGATED:-}" = 1 ] || exit 0

max_tries=3
log=${HQ_STOP_LOG:-${XDG_STATE_HOME:-$HOME/.local/state}/agent-stops.log}
here=$(cd "$(dirname "$0")" && pwd)
input=$(cat)

{ IFS= read -r session; IFS= read -r transcript; IFS= read -r cwd; IFS= read -r source; } < <(printf '%s' "$input" | node -e '
let s = "";
process.stdin.on("data", (d) => (s += d)).on("end", () => {
  let j = {};
  try { j = JSON.parse(s); } catch {}
  for (const k of ["session_id", "transcript_path", "cwd", "source"]) console.log(typeof j[k] === "string" ? j[k].replace(/\n/g, "") : "");
});')
session=$(printf '%s' "$session" | tr -cd 'A-Za-z0-9_-')

# The checks run in the tree the session works in, which may be a worktree of this repo.
top=$(git -C "${cwd:-${CLAUDE_PROJECT_DIR:-$PWD}}" rev-parse --show-toplevel 2>/dev/null) || exit 0
cd "$top" || exit 0

note() {
  mkdir -p "$(dirname "$log")" 2>/dev/null
  printf '%s %s session=%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$top" "${session:-?}" "$1" >>"$log" 2>/dev/null
}

tree() { { git rev-parse HEAD; git diff HEAD; git ls-files -z -o --exclude-standard | xargs -0 cksum --; } 2>/dev/null | cksum; }

# Per user: without a session id or a private state dir there are no counters or markers.
state=${TMPDIR:-/tmp}/check-on-stop-$(id -u)
if [ -z "$session" ] || ! mkdir -p "$state" 2>/dev/null || [ ! -w "$state" ] || [ ! -O "$state" ]; then
  state=
fi

if [ "${1:-}" = --start ]; then
  [ -n "$state" ] || exit 0
  case $source in
  # Only a fresh session has no work of its own yet; a resume without a record keeps checking every stop.
  startup | "") [ -f "$state/$session.start" ] || printf '%s\n%s\n' "$top" "$(tree)" >"$state/$session.start" ;;
  # Background tasks from before a resume died with the old process
  resume) date +%s000 >"$state/$session.resumed" ;;
  esac
  exit 0
fi

report_check() {
  [ -n "$transcript" ] && [ -f "$transcript" ] || return 0
  [ -n "$state" ] && [ -f "$state/$session.unreported" ] && return 0
  node "$here/reported.mjs" "$transcript" "${HQ_REPORT_TO:-}" "$([ -n "$state" ] && cat "$state/$session.resumed" 2>/dev/null)"
  # 2: no report yet, but a background task it started still runs, so it's waiting, not done
  case $? in 0 | 2) return 0 ;; esac
  note "ended without a report to ${HQ_REPORT_TO:-its orchestrator}"
  [ -z "$state" ] || : >"$state/$session.unreported"
}

if [ ! -f scripts/check.sh ] || [ "${HQ_NO_CHECK:-}" = 1 ]; then
  report_check
  exit 0
fi

if [ -z "$state" ]; then
  note "skipped scripts/check.sh: no session id, or no private state dir under ${TMPDIR:-/tmp}"
  report_check
  exit 0
fi
tries_file=$state/$session.tries
pass_file=$state/$session.passed
start_file=$state/$session.start

# Nothing in this tree changed since the session started: it has no work of its own to check.
if [ -f "$start_file" ] && [ "$(cat "$start_file")" = "$(printf '%s\n%s' "$top" "$(tree)")" ]; then
  report_check
  exit 0
fi

# Same tree as the last passing run: nothing to check again.
if [ -f "$pass_file" ] && [ "$(cat "$pass_file")" = "$(tree)" ]; then
  report_check
  exit 0
fi

# The cap holds for the whole session: once it gave up, later stops don't send the agent back.
tries=$(cat "$tries_file" 2>/dev/null || echo 0)
case $tries in '' | *[!0-9]*) tries=0 ;; esac
if [ "$tries" -ge "$max_tries" ]; then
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

tries=$((tries + 1))
echo "$tries" >"$tries_file" 2>/dev/null || exit 0
if [ "$tries" -ge "$max_tries" ]; then
  echo "scripts/check.sh still fails after $max_tries tries; letting the session stop." >&2
  note "ended with scripts/check.sh failing after $max_tries tries"
  report_check
  exit 0
fi

printf '%s\n' "$out" | tail -n 60 >&2
echo "scripts/check.sh failed (try $tries of $max_tries). Fix what it reports, then finish your turn." >&2
exit 2
