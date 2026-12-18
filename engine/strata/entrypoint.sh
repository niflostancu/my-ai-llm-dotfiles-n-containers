#!/bin/sh
# Entry point wrapper: passes STRATA_ARGS to `strata launch`, keeping the stock
# entrypoint's run lifecycle. Without STRATA_ARGS (or for non-run commands) it
# delegates to the image's /opt/strata/entrypoint.sh unchanged.
#
# The stock entrypoint rewrites `$@` to its own `strata launch ...` line, so it
# has no hook for extra CLI flags; the raw-args path below builds that line
# itself and keeps the container alive / stops the server like the stock one.
set -u

if [ -z "${STRATA_ARGS:-}" ] || { [ "$#" -gt 0 ] && [ "$1" != "run" ] && [ "$1" != "serve" ]; }; then
	exec /opt/strata/entrypoint.sh "$@"
fi

APP=/opt/strata
STRATA="$APP/terminal/bin/strata"
PYBIN="$APP/terminal/python/bin/python3"
PORT="${PORT:-8080}"
KEY_FILE="${STRATA_KEY_FILE:-/data/state/api-key}"

mkdir -p /data/state /data/home /data/install /data/Strata-data /run 2>/dev/null ||
	{ echo "[X] /data is not writable. Mount a volume there: -v strata-data:/data" >&2; exit 1; }

key="${API_KEY:-}"
if [ -z "$key" ] && [ -n "${API_KEY_FILE:-}" ]; then
	[ -r "$API_KEY_FILE" ] || { echo "[X] API_KEY_FILE=$API_KEY_FILE cannot be read." >&2; exit 1; }
	key=$(tr -d '\r\n' < "$API_KEY_FILE")
fi

# Same base flags the stock entrypoint uses; STRATA_ARGS comes last so its
# options win (argparse keeps the last value for repeated flags).
set -- launch --no-tui --access lan --port "$PORT" --data-dir /data/Strata-data
set -f
# shellcheck disable=SC2086
set -- "$@" $STRATA_ARGS
set +f
[ -n "$key" ] && set -- "$@" --api-key-env STRATA_LAUNCH_KEY

stopping=""
launch_pid=""
on_term() {
	stopping=1
	if [ -n "$launch_pid" ] && kill -0 "$launch_pid" 2>/dev/null; then
		kill -INT "$launch_pid" 2>/dev/null
		i=0
		while kill -0 "$launch_pid" 2>/dev/null && [ "$i" -lt 30 ]; do sleep 1; i=$((i + 1)); done
		kill -TERM "$launch_pid" 2>/dev/null || true
	fi
	"$STRATA" launch --stop || true
	exit 0
}
trap on_term TERM INT

# A background job in a non-interactive shell ignores SIGINT; reset it so the
# launch can stop a download/load cleanly (same trick as the stock entrypoint).
RESET_INT='import os, signal, sys; signal.signal(signal.SIGINT, signal.SIG_DFL); os.execv(sys.argv[1], sys.argv[1:])'
if [ -n "$key" ]; then
	STRATA_LAUNCH_KEY="$key" "$PYBIN" -c "$RESET_INT" "$STRATA" "$@" &
else
	"$PYBIN" -c "$RESET_INT" "$STRATA" "$@" &
fi
launch_pid=$!
wait "$launch_pid"
rc=$?
launch_pid=""
[ -n "$stopping" ] && exit 0
if [ "$rc" -ne 0 ]; then
	echo "[X] strata launch stopped with code $rc (the lines above say why)." >&2
	exit "$rc"
fi

( umask 077; "$STRATA" launch --show-key > "$KEY_FILE" 2>/dev/null ) || true
[ -s "$KEY_FILE" ] || rm -f "$KEY_FILE"
if [ -z "$key" ]; then
	echo "[!] No API_KEY was set, so Strata made one. Show it with: strata launch --show-key" >&2
fi

bad=0
while [ -z "$stopping" ]; do
	sleep 10 &
	wait $!
	[ -n "$stopping" ] && break
	if "$STRATA" launch --status --output json 2>/dev/null | grep -q '"state": *"ready"'; then bad=0; else bad=$((bad + 1)); fi
	if [ "$bad" -ge 3 ]; then
		echo "[X] The server is no longer running." >&2
		exit 1
	fi
done
