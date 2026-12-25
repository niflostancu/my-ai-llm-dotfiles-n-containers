#!/bin/bash
# Shared helpers and fixtures for the devcontainer runner tests
# (sourced by test-runner.sh).
# shellcheck disable=SC2034,SC2154 # globals set by test-runner.sh

fail() { echo "FAIL: $*" >&2; exit 1; }

assert_py() { # assert_py <python expr using d> — d is parsed JSON from stdin
	python3 -c "import json,sys; d=json.load(sys.stdin); $1" \
		|| fail "assertion failed: $1"
}

# ---------------------------------------------------------------- dry-run ----
run_dry() { # run_dry <fixture> [runner args...]
	local fixture=$1
	shift
	(
		cd "$fixtures/$fixture" || exit
		env \
			DC_AGENT_ROOT="$root" \
			DC_AGENT_WRAPPER_NAME=pi \
			DC_AGENT_HARNESS=pi \
			DC_AGENT_VARIANT=pi \
			DC_AGENT_DEFAULT_NAME="$fixture" \
			DC_AGENT_CMD_JSON='["pi"]' \
			DC_AGENT_VOLUMES_JSON='[]' \
			DC_AGENT_ENV_JSON='[]' \
			DC_AGENT_USAGE_JSON='[]' \
			DC_AGENT_DOCKER_ARGS_JSON='[]' \
			DC_AGENT_DRY_RUN=1 \
			DOCKER_USERNAME=agent \
			DOCKER_ENV="${TEST_DOCKER_ENV:-/nonexistent}" \
			HOME="$tmp/home" \
			node "$runner" "$@"
	)
}

# shared temp fixtures
mkdir -p "$tmp/home/work/myproj/.devcontainer"
printf '{"image":"debian:trixie-slim"}\n' >"$tmp/home/work/myproj/.devcontainer/devcontainer.json"
printf '%s\n' "SECRET=abc\$123" "QUOTED=it's fine" >"$tmp/test.env"
