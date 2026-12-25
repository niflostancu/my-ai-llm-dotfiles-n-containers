#!/bin/bash
# Shared container driver for agent CLIs (pi, goose, claude, opencode, ...).
# Sourced by the per-harness wrappers; not meant to be run directly.
#
# A wrapper sets these vars and ends with `agent_run "$@"`:
#   agent_name     container-name prefix + name used in help   (required)
#   agent_image    image to run                                (required)
#   agent_cmd      array, default command                      (required)
#   agent_home     config dir; default location of the env-file (required)
#   agent_volumes  array, host dirs mounted at the same path in the container
#   agent_env      array, extra `-e VAR=value` pairs
#   agent_usage    array, extra help lines (one per line)
#
# Optional hook, called after the project name is derived (WORKDIR/NAME are
# global) and before argument parsing:
#   agent_setup()  e.g. build a project image, adjust agent_image/DOCKER_ARGS
#
# Caller-provided DOCKER_ARGS are honored (raw leading `docker run` args).

# the wrapper assigns these (see the header above); they are not local to this file
# shellcheck disable=SC2154
_agent_run_dir=$(cd -- "$(dirname -- "$(realpath -e "${BASH_SOURCE[0]}")")" && pwd)
source "$_agent_run_dir/docker-helpers.sh"

AGENT_NET=${AGENT_NET:-ai-agents-net}
AGENT_MEMORY=${AGENT_MEMORY:-4g}
AGENT_CPUS=${AGENT_CPUS:-4}
AGENT_BRIDGE=d-ai-net

agent_usage_() {
	cat <<EOF
Usage: $(basename "$0") [options] [args...]

Run ${agent_name} in a Docker container.

Options:
  --name <name>      Container/project name (default: derived from working directory)
  --cmd              Remaining arguments are the full command (default: ${agent_cmd[0]:-})
  -v, --volume <v>   Extra volume via docker_add_volume (repeatable): bare
                     host path maps like agent_volumes (~ -> /home/<user>, else
                     1:1), source:target[:mode] as with the docker CLI, or
                     target % to copy the exact host path (like the workdir)
  --sudo             Allow sudo inside the container
  --root-shell       Use the root shell
  -h, --help         Show this help

All non-flag arguments (or everything after "--") are passed to the command.

Environment:
  DOCKER_ENV         Path to a docker --env-file (default: ${DOCKER_ENV:-"$agent_home/.env"})
  DOCKER_ARGS        Prepend extra raw docker run arguments (bash array)
  AGENT_NET          Docker network (default: $AGENT_NET)
  AGENT_MEMORY       Docker memory limit (default: $AGENT_MEMORY)
  AGENT_CPUS         Docker CPU limit (default: $AGENT_CPUS)
  AGENT_DEVCONTAINER Build image from .devcontainer if present (default: 1)
  DEBUG             1 = print the docker run line + forward it into the container
EOF
	if ((${#agent_usage[@]})); then printf '%s\n' "${agent_usage[@]}"; fi
}

agent_run() {
	local cmd_args=("${agent_cmd[@]}") cmd_name e v

	# project name from the working directory (falls back to "unknown" for
	# $HOME itself or /, where get_project_name gives up)
	WORKDIR=$PWD
	NAME=$(get_project_name "$WORKDIR") || NAME=unknown

	SUDO=0
	DOCKER_ENV=${DOCKER_ENV:-"$agent_home/.env"}
	# initialize only when unset: caller-provided DOCKER_ARGS are kept and lead
	if [ -z "${DOCKER_ARGS+x}" ]; then DOCKER_ARGS=(); fi

	if declare -F agent_setup >/dev/null; then agent_setup; fi

	# devcontainer projects delegate to the bundled TS runner, which uses the
	# devcontainers/cli programmatic API (Dockerfile + docker-compose) and
	# parses the same flags/env below.
	if [[ -n "${AGENT_DEVCONTAINER_ACTIVE:-}" ]]; then
		DC_AGENT_ROOT=$(cd -- "$_agent_run_dir/.." && pwd)
		export DC_AGENT_ROOT
		export DC_AGENT_WRAPPER_NAME="$agent_name"
		export DC_AGENT_IMAGE="$agent_image"
		export DC_AGENT_DEFAULT_NAME="$NAME"
		export DC_AGENT_HARNESS="${AGENT_DEVCONTAINER_HARNESS:-}"
		export DC_AGENT_VARIANT="${AGENT_DEVCONTAINER_VARIANT:-}"
		export DC_AGENT_CMD_JSON DC_AGENT_VOLUMES_JSON DC_AGENT_ENV_JSON DC_AGENT_USAGE_JSON DC_AGENT_DOCKER_ARGS_JSON
		DC_AGENT_CMD_JSON=$(jq -cn '$ARGS.positional' --args ${agent_cmd[@]+"${agent_cmd[@]}"})
		DC_AGENT_VOLUMES_JSON=$(jq -cn '$ARGS.positional' --args ${agent_volumes[@]+"${agent_volumes[@]}"})
		DC_AGENT_ENV_JSON=$(jq -cn '$ARGS.positional' --args ${agent_env[@]+"${agent_env[@]}"})
		DC_AGENT_USAGE_JSON=$(jq -cn '$ARGS.positional' --args ${agent_usage[@]+"${agent_usage[@]}"})
		DC_AGENT_DOCKER_ARGS_JSON=$(jq -cn '$ARGS.positional' --args ${DOCKER_ARGS[@]+"${DOCKER_ARGS[@]}"})
		export DOCKER_ENV AGENT_NET AGENT_MEMORY AGENT_CPUS AGENT_BRIDGE DEBUG DOCKER_USERNAME
		exec "$_agent_run_dir/devcontainer/runner/run.sh" "$@"
	fi

	while [ $# -gt 0 ]; do
		case "$1" in
		-h | --help) agent_usage_; exit 0 ;;
		--name) NAME="$2"; shift 2 ;;
		--cmd) cmd_args=(); shift ;;
		-v | --volume)
			[[ -n ${2:-} ]] || { echo "$(basename "$0"): -v/--volume requires an argument" >&2; exit 2; }
			docker_add_volume_arg "$2"; shift 2 ;;
		--sudo) SUDO=1; shift ;;
		--root-shell) cmd_args=(--root-shell); shift ;;
		-- | *)
			[[ "$1" != "--" ]] || shift
			cmd_args+=("$@")
			break
			;;
		esac
	done

	cmd_name=${cmd_args[0]:-unknown}
	DOCKER_ARGS+=(
		-i --name "ai-ag-${agent_name}-${NAME}-${cmd_name}" --rm
		# run tini as PID 1 (agents spawn lots of children)
		--init
		# prevent accidental DoS
		--memory="$AGENT_MEMORY" --cpus="$AGENT_CPUS"
		--network "$AGENT_NET"
		--add-host=host.docker.internal:host-gateway
		--workdir "$WORKDIR"
		-e "AGENT_UID=$(id -u)" -e "AGENT_GID=$(id -g)" -e "SUDO=$SUDO"
	)
	# forward DEBUG so the entrypoint / UID scripts log what they are doing
	if [[ "${DEBUG:-0}" -gt 0 ]]; then DOCKER_ARGS+=(-e "DEBUG=$DEBUG"); fi
	for e in "${agent_env[@]}"; do DOCKER_ARGS+=(-e "$e"); done
	if [ -t 0 ]; then DOCKER_ARGS+=(-t); fi
	if [[ -f "$DOCKER_ENV" ]]; then DOCKER_ARGS+=(--env-file "$DOCKER_ENV"); fi

	docker_add_volume "$WORKDIR" "$WORKDIR"
	for v in "${agent_volumes[@]}"; do
		# leave 2nd argument empty for auto container path (~ -> /home/agent)
		docker_add_volume "$v"
	done

	docker network create -d bridge \
		-o "com.docker.network.bridge.name"="$AGENT_BRIDGE" \
		"$AGENT_NET" &>/dev/null || true

	if [[ "${DEBUG:-0}" -gt 0 ]]; then
		echo docker run "${DOCKER_ARGS[@]}" "$agent_image" "${cmd_args[@]}"
	fi
	exec docker run "${DOCKER_ARGS[@]}" "$agent_image" "${cmd_args[@]}"
}
