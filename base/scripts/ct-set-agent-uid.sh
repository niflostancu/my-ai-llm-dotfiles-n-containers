#!/bin/sh
set -e

# AGENT_USER — the user the entrypoint should gosu to.
# Sourced by entrypoint-base.sh.
AGENT_USER=${AGENT_USER:-agent}

if [ -n "$AGENT_UID" ]; then
	AGENT_GID=${AGENT_GID:-"$AGENT_UID"}

	if [ -n "$DEBUG" ]; then
		echo "Adjusting agent identity: UID=$AGENT_UID, GID=$AGENT_GID" >&2
	fi

	# project images may already define the target UID (e.g. UID/GID 1000)
	# Adopt the existing one instead of colliding
	existing=$(getent passwd "$AGENT_UID" | cut -d: -f1)
	if [ -n "$existing" ]; then
		AGENT_USER=$existing
	else
		# if some other group already has the GID, adopt it as agent's primary
		# group instead of groupmod'ing a duplicate
		if getent group "$AGENT_GID" >/dev/null; then
			usermod -g "$AGENT_GID" agent
		else
			groupmod -g "$AGENT_GID" ai-agents
		fi
		[ "$(id -u agent)" = "$AGENT_UID" ] || usermod -u "$AGENT_UID" agent
	fi

	# agent home must be writable by the runtime user (but do not cross mountpoints)
	mkdir -p /home/agent
	find /home/agent -xdev -writable -exec chown "${AGENT_UID}:${AGENT_GID}" '{}' '+'
fi

# the requested user must exist here (a devcontainer's remoteUser may not match
# the image the harness runs); otherwise gosu would abort the container
existing=$(getent passwd "$AGENT_USER" | cut -d: -f1)
if [ -z "$existing" ]; then
	if [ -n "$DEBUG" ]; then
		echo "No user '$AGENT_USER' in this image, falling back to agent" >&2
	fi
	AGENT_USER=agent
fi

export AGENT_USER

# optional sudo rights for the agent user (usually set by docker)
if [ "${SUDO:-0}" = "1" ]; then
	printf '%s ALL=(ALL) NOPASSWD: ALL\n' "${AGENT_USER:-agent}" > /etc/sudoers.d/agent
	chmod 0440 /etc/sudoers.d/agent
	[ -z "$DEBUG" ] || echo "Enabled passwordless sudo for ${AGENT_USER:-agent}" >&2
fi
