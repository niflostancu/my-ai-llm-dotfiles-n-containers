#!/bin/bash
set -e

. /usr/local/bin/ct-set-agent-uid.sh

# devcontainers/cli runs feature entrypoints as a startup hook without
# arguments (before its keepalive shell); just do the UID/sudo setup and return.
if [ $# -eq 0 ]; then
	exit 0
fi
if [ "$1" = "--root-shell" ]; then
	exec /usr/bin/bash
fi
# chain the devcontainer image's original entrypoint (if any)
ORIG_ENTRYPOINT=${AGENT_ORIG_ENTRYPOINT:-${PI_ORIG_ENTRYPOINT:-}}
if [ -n "$ORIG_ENTRYPOINT" ] && [ "$ORIG_ENTRYPOINT" != "null" ]; then
	# yeah, it's the JSON as originally extracted by `docker image inspect`
	mapfile -t ORIG_ENTRY < <(jq -r '.[]' <<<"$ORIG_ENTRYPOINT")
	exec "${ORIG_ENTRY[@]}" gosu "${AGENT_USER:-agent}" "$@"
fi
exec gosu "${AGENT_USER:-agent}" "$@"
