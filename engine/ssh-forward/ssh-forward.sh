#!/bin/bash
# SSH port-forward pseudo-engine: `ssh -N -L bind:local:remote:remote_port target`.
# Runs via the base image's entrypoint (gosu to `agent`, whose ~/.ssh is the
# host's, mounted read-only). Configured entirely via SSH_FORWARD_* env vars
# (see engine.mk); all are optional except SSH_FORWARD_TARGET.
set -euo pipefail

[ -n "${SSH_FORWARD_TARGET:-}" ] || {
	echo "ssh-forward: SSH_FORWARD_TARGET is empty!" >&2
	exit 2
}

dest=${SSH_FORWARD_TARGET}
[ -n "${SSH_FORWARD_USER:-}" ] && dest="${SSH_FORWARD_USER}@${dest}"

args=(-N -L "${SSH_FORWARD_LOCAL_BIND:-127.0.0.1}:${SSH_FORWARD_LOCAL_PORT:-11444}:${SSH_FORWARD_REMOTE_HOST:-localhost}:${SSH_FORWARD_REMOTE_PORT:-11444}")
[ -n "${SSH_FORWARD_PORT:-}" ] && args+=(-p "$SSH_FORWARD_PORT")
[ -n "${SSH_FORWARD_IDENTITY_FILE:-}" ] && args+=(-i "$SSH_FORWARD_IDENTITY_FILE")

# Word-split on purpose: OPTIONS / EXTRA_ARGS are space-separated flag lists.
set -f
if [ -n "${SSH_FORWARD_OPTIONS:-}" ]; then
	# shellcheck disable=SC2086
	set -- ${SSH_FORWARD_OPTIONS}
	args+=("$@")
fi
if [ -n "${SSH_FORWARD_EXTRA_ARGS:-}" ]; then
	# shellcheck disable=SC2086
	set -- ${SSH_FORWARD_EXTRA_ARGS}
	args+=("$@")
fi
set +f

exec ssh "${args[@]}" "$dest"
