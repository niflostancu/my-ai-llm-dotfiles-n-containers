#!/bin/bash
# Devcontainer support, shared by every harness wrapper.
#
#   dc_agent_setup <harness> <image> [variant]
#
# If the current project ships .devcontainer/devcontainer.json (or
# .devcontainer.json), mark the run as devcontainer-backed. agent_run() then
# delegates to the TypeScript runner in base/devcontainer/runner/, which uses
# the bundled devcontainers/cli programmatic API for both image/Dockerfile and
# dockerComposeFile projects (multi-container compose included).
# AGENT_DEVCONTAINER=0 opts out.
#
# Adding a harness: create <harness>/devcontainer/harness.sh defining
# install_harness(), then call dc_agent_setup <harness> "$agent_image" from its
# agent_setup() hook (see pi/pi-agent.sh).

# shellcheck disable=SC2034,SC2154 # globals read by agent-run.sh / the wrappers
_dc_dir=$(cd -- "$(dirname -- "$(realpath -e "${BASH_SOURCE[0]}")")" && pwd)
_dc_root=$(cd -- "$_dc_dir/../.." && pwd)

# expands devcontainer.json variables for remoteUser
# (${localEnv:NAME}, ${env:NAME}, ${containerEnv:NAME} with optional :default,
# ${localWorkspaceFolder(Basename)}, ${containerWorkspaceFolder(Basename)},
# ${containerUserHomeFolder})
dc_expand() {
	local s=$1 dc_clean=$2 workdir=$3 k rest name def v
	while [[ $s =~ \$\{([A-Za-z_][A-Za-z0-9_]*)(:([^}]*))?\} ]]; do
		k=${BASH_REMATCH[1]}; rest=${BASH_REMATCH[3]-}
		case $k in
			localEnv|env)
				if [[ $rest == *":"* ]]; then
					name=${rest%%:*}; def=${rest#*:}
					v=${!name}; [[ -n $v ]] || v=$def
				else v=${!rest-}; fi ;;
			containerEnv)
				v=$(jq -r --arg k "${rest%%:*}" '.containerEnv[$k] // empty' <<<"$dc_clean")
				[[ -n $v || $rest != *":"* ]] || v=${rest#*:} ;;
			localWorkspaceFolder|containerWorkspaceFolder) v=$workdir ;;
			localWorkspaceFolderBasename|containerWorkspaceFolderBasename) v=$(basename "$workdir") ;;
			containerUserHomeFolder) v=/home/agent ;;
			*) v= ;;
		esac
		if [[ $v == *"\${$k"* ]]; then v=; fi
		s=${s/"\${$k${rest:+:$rest}}"/$v}
	done
	printf '%s' "$s"
}

# WORKDIR/NAME come from agent_run(); DOCKER_USERNAME is used by wrappers to
# build container-side config paths.
# shellcheck disable=SC2153,SC2154
dc_agent_setup() {
	local harness=$1 image=$2 variant=${3:-$1}
	local dc_json="$WORKDIR/.devcontainer/devcontainer.json"
	[[ -f "$dc_json" ]] || dc_json="$WORKDIR/.devcontainer.json"
	[[ -f "$dc_json" ]] || return 0
	[[ "${AGENT_DEVCONTAINER:-${PI_DEVCONTAINER:-1}}" == 1 ]] || return 0
	if [[ ! -f "$_dc_root/$harness/devcontainer/harness.sh" ]]; then
		echo "devcontainer: no $harness/devcontainer/harness.sh, using $image" >&2
		return 0
	fi

	AGENT_DEVCONTAINER_ACTIVE=1
	AGENT_DEVCONTAINER_HARNESS=$harness
	AGENT_DEVCONTAINER_VARIANT=$variant

	# honor the project's remoteUser for container-side path conventions
	local dc_clean remote_user
	dc_clean=$(sed '/^[[:space:]]*\/\//d' "$dc_json")
	remote_user=$(jq -r '.remoteUser // empty' <<<"$dc_clean")
	if [[ -n "$remote_user" ]]; then
		DOCKER_USERNAME="$(dc_expand "$remote_user" "$dc_clean" "$WORKDIR")"
	fi
}
