#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/cg-run-file-lock-autocopy.XXXXXX")"
HOST_PATH="${PATH:?PATH is required}"
HOST_LD_PRELOAD="${LD_PRELOAD:-}"
trap 'rm -rf "$TMP_ROOT"' EXIT
BIN="$TMP_ROOT/bin"; HOME_DIR="$TMP_ROOT/home"; STATE="$HOME_DIR/.chatgpt-lanes"; OUT="$HOME_DIR/.chatgpt-output"; TMP="$TMP_ROOT/tmp"
mkdir -p "$BIN" "$STATE/lanes/chat-alpha" "$STATE/locks" "$OUT" "$TMP"
install -m0755 "$ROOT/bin/cg-run-file" "$BIN/cg-run-file"
install -m0755 "$ROOT/bin/cg-run-file-driver-v1" "$BIN/cg-run-file-driver-v1"
cat >"$BIN/cgrun" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
run_id="${CG_RUN_ID:-none}"
out="${CG_OUTPUT_DIR:-$HOME/.chatgpt-output}"
log="$out/runs/$run_id/run.log"
mkdir -p "$(dirname "$log")"
: >"$log"
printf '%s\n' 'RESULT: CGRUN_STUB_ENTER' | tee -a "$log"
set +e
if [ "${1:-}" = "--exec" ]; then
  shift
  "$@" 2>&1 | tee -a "$log"
  rc="${PIPESTATUS[0]}"
else
  bash -c "${1:-}" 2>&1 | tee -a "$log"
  rc="${PIPESTATUS[0]}"
fi
set -e
printf 'RESULT: CGRUN_STUB_EXIT command_exit_code=%s\n' "$rc" | tee -a "$log"
exit "$rc"
STUB
chmod 0755 "$BIN/cgrun"
printf '%s\n' chat-alpha >"$STATE/current_lane"
printf '%s\n' 'CG_LANE_ID=chat-alpha' 'CG_LANE_SCOPE=pixel' 'CG_LANE_HOST=pixel' 'CG_LANE_ROUTE_CLASS=none' 'CG_LANE_SECRET_CLASS=sensitive' >"$STATE/lanes/chat-alpha/meta.env"
cat >"$TMP/payload.sh" <<'PAYLOAD'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' 'RESULT: PAYLOAD_OK'
PAYLOAD
chmod 0755 "$TMP/payload.sh"
run_clean() { env -i PATH="$BIN:$HOST_PATH" LD_PRELOAD="$HOST_LD_PRELOAD" HOME="$HOME_DIR" TMPDIR="$TMP" CG_LANE_STATE_DIR="$STATE" CG_OUTPUT_DIR="$OUT" CGFLOW_EXPECTED_MARKER="${CGFLOW_EXPECTED_MARKER:-}" bash "$BIN/cg-run-file" "$@"; }

# Explicit lane remains alpha even when another chat selects beta globally.
mkdir -p "$STATE/lanes/chat-beta"
printf "chat-beta\n" > "$STATE/current_lane"
printf "CG_LANE_SCOPE=pixel\nCG_LANE_HOST=pixel\nCG_LANE_ROUTE_CLASS=read-only\nCG_LANE_SECRET_CLASS=none\n" > "$STATE/lanes/chat-beta/meta.env"
CGFLOW_EXPECTED_MARKER="RESULT: CG_MULTILANE_VERIFY_STATIC_PASS" run_clean "$TMP/payload.sh" verify pixel pixel none sensitive chat-alpha > "$TMP_ROOT/explicit.out" 2>&1
grep -Fq "RESULT: CG_MULTILANE_VERIFY_STATIC_PASS" "$TMP_ROOT/explicit.out"
! grep -Fq "RESULT: PAYLOAD_OK" "$TMP_ROOT/explicit.out" || exit 1
grep -Fq "chat_lane=chat-alpha" "$TMP_ROOT/explicit.out"
[ -s "$STATE/lanes/chat-alpha/latest.run_id" ]
[ ! -e "$STATE/lanes/chat-beta/latest.run_id" ]
set +e
run_clean "$TMP/payload.sh" verify pixel pixel read-only sensitive chat-alpha > "$TMP_ROOT/mismatch.out" 2>&1
mismatch_rc=$?
set -e
[ "$mismatch_rc" -eq 70 ]
grep -Fq "outcome=lane_binding_mismatch" "$TMP_ROOT/mismatch.out"
[ ! -e "$STATE/lanes/chat-beta/latest.run_id" ]
printf "%s\n" "PASS explicit_lane_metadata_mismatch_fail_closed"

printf "chat-alpha\n" > "$STATE/current_lane"
printf "%s\n" "PASS cross_chat_lane_isolation"

# Verify must never evaluate shell or Python bodies; preserve receipt/lane binding.
static_marker='RESULT: CG_MULTILANE_VERIFY_STATIC_PASS'
sentinel="$HOME_DIR/verify-sentinel"
shell_payload="$TMP/native-mutate.sh"
printf '%s\n' '#!/data/data/com.termux/files/usr/bin/bash' 'set -euo pipefail' 'printf x > "$HOME/verify-sentinel"' 'printf "%s\n" "RESULT: MUTATION_EXECUTED"' > "$shell_payload"
sh_payload="$TMP/native-mutate-posix.sh"
cp "$shell_payload" "$sh_payload"
sed -i '1s|/bin/bash$|/bin/sh|; /set -euo pipefail/d' "$sh_payload"
python_payload="$TMP/native-mutate.py"
printf '%s\n' '#!/data/data/com.termux/files/usr/bin/python3' 'from pathlib import Path' 'Path.home().joinpath("verify-sentinel").write_text("x")' 'print("RESULT: MUTATION_EXECUTED")' > "$python_payload"
chmod 0755 "$shell_payload" "$sh_payload" "$python_payload"
for candidate in "$shell_payload" "$sh_payload" "$python_payload"; do
  for expected in '' 'RESULT: LEGACY_RUNTIME_PASS'; do
    set +e
    CGFLOW_EXPECTED_MARKER="$expected" run_clean "$candidate" verify pixel pixel none sensitive chat-alpha > "$TMP_ROOT/legacy.out" 2>&1
    rc=$?
    set -e
    [ "$rc" -eq 72 ]; [ ! -e "$sentinel" ]
    grep -Fq 'RESULT: CG_MULTILANE_VERIFY_MIGRATION_REQUIRED' "$TMP_ROOT/legacy.out"
    ! grep -Fq 'CG_MULTILANE_PAYLOAD_START' "$TMP_ROOT/legacy.out" || exit 1
  done
  CGFLOW_EXPECTED_MARKER="$static_marker" run_clean "$candidate" VERIFY pixel pixel none sensitive chat-alpha > "$TMP_ROOT/static.out" 2>&1
  grep -Fq "$static_marker outcome=static_validation_only payload_executed=no" "$TMP_ROOT/static.out"
  ! grep -Fq 'CG_MULTILANE_PAYLOAD_START' "$TMP_ROOT/static.out" || exit 1
  [ ! -e "$sentinel" ]
  set +e
  CGFLOW_EXPECTED_MARKER="$static_marker" run_clean "$candidate" run pixel pixel none sensitive chat-alpha > "$TMP_ROOT/wrongmode.out" 2>&1
  rc=$?
  set -e
  [ "$rc" -eq 72 ]; [ ! -e "$sentinel" ]
  grep -Fq 'RESULT: CG_MULTILANE_VERIFY_MODE_MISMATCH' "$TMP_ROOT/wrongmode.out"
  CGFLOW_EXPECTED_MARKER='RESULT: MUTATION_EXECUTED' run_clean "$candidate" run pixel pixel none sensitive chat-alpha > "$TMP_ROOT/run.out" 2>&1
  grep -Fq 'RESULT: MUTATION_EXECUTED' "$TMP_ROOT/run.out"
  [ "$(cat "$sentinel")" = x ]
  rm -- "$sentinel"
done
set +e
run_clean "$shell_payload" '' pixel pixel none sensitive chat-alpha > "$TMP_ROOT/default.out" 2>&1
rc=$?
set -e
[ "$rc" -eq 72 ]; [ ! -e "$sentinel" ]
grep -Fq 'RESULT: CG_MULTILANE_VERIFY_MIGRATION_REQUIRED' "$TMP_ROOT/default.out"
bad_shell="$TMP/bad.sh"
printf '%s\n' '#!/usr/bin/env bash' 'if then' > "$bad_shell"
chmod 0755 "$bad_shell"
set +e
CGFLOW_EXPECTED_MARKER="$static_marker" run_clean "$bad_shell" verify pixel pixel none sensitive chat-alpha > "$TMP_ROOT/invalid.out" 2>&1
rc=$?
set -e
[ "$rc" -eq 72 ]; [ ! -e "$sentinel" ]
! grep -Fq "$static_marker" "$TMP_ROOT/invalid.out" || exit 1
[ "$(cat "$STATE/current_lane")" = chat-alpha ]
[ ! -e "$STATE/lanes/chat-beta/latest.run_id" ]
printf '%s\n' 'PASS verify_static_shell_python_no_execution' 'PASS legacy_default_verify_fails_closed' 'PASS run_positive_and_mode_mismatch' 'PASS verify_invalid_syntax_fails_closed'


stale_lock="$STATE/locks/lane-chat-alpha"
mkdir -p "$stale_lock"; printf '%s\n' old-interrupted-run >"$stale_lock/run_id"; printf '%s\n' 999999 >"$stale_lock/pid"; printf '%s\n' '2026-08-09T16:29:57+02:00' >"$stale_lock/created_at"
stale_out="$TMP_ROOT/stale.out"
run_clean "$TMP/payload.sh" run pixel >"$stale_out" 2>&1
grep -Fq 'RESULT: CGRUN_STUB_ENTER' "$stale_out"
grep -Fq 'RESULT: CG_MULTILANE_STALE_LOCK_RECOVERED lock=lane-chat-alpha holder=old-interrupted-run' "$stale_out"
grep -Fq 'RESULT: PAYLOAD_OK' "$stale_out"
grep -Fq 'RESULT: CG_MULTILANE_RUN_FILE_OK outcome=success' "$stale_out"
[ ! -d "$stale_lock" ]

mkdir -p "$stale_lock"; printf '%s\n' live-run >"$stale_lock/run_id"; printf '%s\n' "$$" >"$stale_lock/pid"; awk '{print $22}' "/proc/$$/stat" >"$stale_lock/pid_start_ticks"; printf '%s\n' "$(date -Is)" >"$stale_lock/created_at"
live_out="$TMP_ROOT/live.out"
set +e; run_clean "$TMP/payload.sh" run pixel >"$live_out" 2>&1; live_rc=$?; set -e
[ "$live_rc" -eq 75 ]
grep -Fq 'RESULT: CGRUN_STUB_ENTER' "$live_out"
grep -Fq 'FAIL: lock_busy lock=lane-chat-alpha holder=live-run' "$live_out"
grep -Fq 'RESULT: CG_MULTILANE_LOCK_BUSY outcome=blocked lock=lane-chat-alpha holder=live-run workflow_exit_id=WORKFLOW_CONCURRENCY_RETRY workflow_exit_code=75' "$live_out"
grep -Fq 'RESULT: CGRUN_STUB_EXIT command_exit_code=75' "$live_out"
[ -d "$stale_lock" ]
printf '%s\n' 'PASS stale_lock_is_recovered' 'PASS live_lock_remains_blocked' 'PASS lock_busy_occurs_inside_cgrun_exec_path'
printf '%s\n' 'RESULT: CG_RUN_FILE_LOCK_AUTOCOPY_VERIFY_DONE outcome=success workflow_exit_code=0'
