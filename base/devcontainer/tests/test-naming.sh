#!/bin/bash
# Naming scheme tests (bash get_project_name + runner fallback).
# shellcheck disable=SC2034,SC2154 # globals from test-runner.sh/lib.sh and sourced fragments
# --------------------------------------------------------- naming scheme ----
bash_name() { # bash_name <home> <path> — get_project_name (empty on failure)
	HOME=$1 bash -c 'source "$1"; get_project_name "$2"' _ "$root/base/docker-helpers.sh" "$2" 2>/dev/null || true
}
[[ $(bash_name /home/u /home/u/Didactic/ISC/vm) == didacti-isc-vm ]] || fail "bash slug didactic-isc-vm"
[[ $(bash_name /home/u /home/u/Personal/ci/vm) == persona-ci-vm ]] || fail "bash slug personal-ci-vm"
[[ $(bash_name /home/u /home/u/work/myproj) == work-myproj ]] || fail "bash slug work-myproj"
[[ $(bash_name /home/u /home/u/a/b/c/d/vm) == c-d-vm ]] || fail "bash slug max 3 components"
[[ $(bash_name /home/u "/home/u/My Project/My_App") == my-proj-my-app ]] || fail "bash slug sanitization/truncation"
[[ $(bash_name /home/u /home/u/abcdefghij) == abcdefg ]] || fail "bash slug truncates to 7"
[[ $(bash_name /home/u /home/u/work) == work ]] || fail "bash slug single component"
[[ -z $(bash_name /home/u /home/u) ]] || fail "bash slug should reject HOME"
[[ $(bash_name /home/u /tmp/elsewhere) == tmp-elsewhe ]] || fail "bash slug outside HOME"
[[ $(bash_name /home/u /opt/a/b/c) == a-b-c ]] || fail "bash slug outside HOME max 3"
[[ -z $(bash_name /home/u /) ]] || fail "bash slug should reject filesystem root"

# TS fallback (no DC_AGENT_DEFAULT_NAME) + wrapper-derived name on a nested project
named=$(
	cd "$tmp/home/work/myproj" || exit
	env DC_AGENT_ROOT="$root" DC_AGENT_WRAPPER_NAME=pi DC_AGENT_HARNESS=pi DC_AGENT_VARIANT=pi \
		DC_AGENT_CMD_JSON='["pi"]' DC_AGENT_VOLUMES_JSON='[]' DC_AGENT_ENV_JSON='[]' \
		DC_AGENT_USAGE_JSON='[]' DC_AGENT_DOCKER_ARGS_JSON='[]' DC_AGENT_DRY_RUN=1 \
		DOCKER_USERNAME=agent DOCKER_ENV=/nonexistent HOME="$tmp/home" \
		node "$runner"
)
echo "$named" | assert_py "
assert d['projectName'] == 'ai-ag-pi-work-myproj'
assert d['containerName'] == 'ai-ag-pi-work-myproj-pi'
assert d['imageName'] == 'personal/ai-ag-pi-work-myproj'
"
# outside $HOME: absolute path tail (last 3 components: tests/fixtures/plain, 7-char truncated)
outside=$(
	cd "$fixtures/plain" || exit
	env DC_AGENT_ROOT="$root" DC_AGENT_WRAPPER_NAME=pi DC_AGENT_HARNESS=pi DC_AGENT_VARIANT=pi \
		DC_AGENT_CMD_JSON='["pi"]' DC_AGENT_VOLUMES_JSON='[]' DC_AGENT_ENV_JSON='[]' \
		DC_AGENT_USAGE_JSON='[]' DC_AGENT_DOCKER_ARGS_JSON='[]' DC_AGENT_DRY_RUN=1 \
		DOCKER_USERNAME=agent DOCKER_ENV=/nonexistent HOME=/nonexistent \
		node "$runner"
)
echo "$outside" | assert_py "
assert d['projectName'] == 'ai-ag-pi-tests-fixture-plain'
"

named_wrapper=$(
	cd "$tmp/home/work/myproj" || exit
	env HOME="$tmp/home" XDG_CACHE_HOME="$tmp/cache" DOCKER_ENV=/nonexistent DC_AGENT_DRY_RUN=1 \
		"$root/pi/pi-agent.sh" -- pi 2>/dev/null
)
echo "$named_wrapper" | assert_py "
assert d['projectName'] == 'ai-ag-pi-work-myproj'
assert d['containerName'] == 'ai-ag-pi-work-myproj-pi'
assert d['imageName'] == 'personal/ai-ag-pi-work-myproj'
"
