#!/bin/bash
# Wrapper integration tests against the stubbed docker CLI.
# shellcheck disable=SC2034,SC2154 # globals from test-runner.sh/lib.sh and sourced fragments
# ------------------------------------------------------------------ stub ----
mkdir -p "$tmp/stub/bin" "$tmp/state"
cp "$here/stub/docker" "$tmp/stub/bin/docker"
cp "$here/stub/compose_config.py" "$tmp/state/compose_config.py"
chmod +x "$tmp/stub/bin/docker"

# --------------------------------------------------- wrapper integration ----
run_wrapper() { # run_wrapper <fixture> [args...]
	local fixture=$1
	shift
	(
		cd "$fixtures/$fixture"
		env \
			HOME="$tmp/home" \
			XDG_CACHE_HOME="$tmp/cache" \
			PATH="$tmp/stub/bin:$PATH" \
			STUB_DIR="$tmp/state" \
			DOCKER_ENV="$tmp/test.env" \
			"$root/pi/pi-agent.sh" --name stubbed "$@"
	)
}

: >"$tmp/state/log"
rm -f "$tmp/state/created" "$tmp/state/labels" "$tmp/state/compose_project"
run_wrapper labvm -- pi --version >/dev/null 2>"$tmp/w.err" || {
	cat "$tmp/w.err" >&2
	fail "compose wrapper run failed"
}
grep -q 'Start: Run:\|Docker Compose override file' "$tmp/w.err" \
	&& fail "verbose devcontainer logs shown without DEBUG=1"
grep -q 'DOCKER: compose --project-name ai-ag-pi-stubbed -f .*labvm/.devcontainer/docker-compose.yml -f .*agent-compose.yml .* build' "$tmp/state/log" \
	|| fail "compose build not invoked with real compose + agent override"
grep -q 'DOCKER: compose --project-name ai-ag-pi-stubbed .* up -d' "$tmp/state/log" \
	|| fail "compose up not invoked"
grep -q 'DOCKER: network connect ai-agents-net cid123' "$tmp/state/log" \
	|| fail "compose container not attached to ai-agents-net"
compose_yml=$(find "$tmp/cache/ai-agent/devcontainer-runner/projects" -path '*/pi-stubbed-*' -name agent-compose.yml -print -quit)
grep -q '^name: ai-ag-pi-stubbed$' "$compose_yml" \
	|| fail "compose override missing top-level name"
grep -q '^    image: personal/ai-ag-pi-stubbed$' "$compose_yml" \
	|| fail "compose image not named with old scheme"
grep -q 'container_name' "$compose_yml" && fail "compose override should not hardcode container_name"
grep -q 'AGENT_EXEC: .*agent-entrypoint.sh.* pi pi --version' "$tmp/state/log" \
	|| fail "agent exec not invoked as expected"
grep -q 'DOCKER: rm -f cid123' "$tmp/state/log" || fail "compose containers not cleaned up"

: >"$tmp/state/log"
rm -f "$tmp/state/created" "$tmp/state/labels" "$tmp/state/compose_project"
run_wrapper plain --cmd -- pi --version >/dev/null 2>"$tmp/w.err" || {
	cat "$tmp/w.err" >&2
	fail "plain wrapper run failed"
}
grep -q 'DOCKER: run .*--mount type=bind,source=.*plain,target=.*plain' "$tmp/state/log" \
	|| fail "plain workspace mount missing"
grep -q 'DOCKER: run .*--name ai-ag-pi-stubbed-pi' "$tmp/state/log" \
	|| fail "plain container name missing"
grep -q 'DOCKER: buildx build .*-t personal/ai-ag-pi-stubbed' "$tmp/state/log" \
	|| fail "plain image not named with old scheme"
grep -q 'vsc-' "$tmp/state/log" && fail "upstream vsc- image name still used"
grep -q 'DOCKER: run .*personal/ai-ag-pi-stubbed' "$tmp/state/log" \
	|| fail "plain container not using renamed image"
grep -q 'DOCKER: run .*--network ai-agents-net' "$tmp/state/log" \
	|| fail "plain network runArg missing"
grep -q 'DOCKER: run .*--entrypoint /bin/sh' "$tmp/state/log" \
	|| fail "plain entrypoint wrapper missing"
grep -q 'AGENT_EXEC: .*agent-entrypoint.sh.* pi --version' "$tmp/state/log" \
	|| fail "plain agent exec not invoked"
grep -q 'DOCKER: rm -f cid123' "$tmp/state/log" || fail "plain container not cleaned up"

# a second instance on the same compose project must fail without touching the first
: >"$tmp/state/log"
: >"$tmp/state/created"
set +e
run_wrapper labvm -- pi --version >/dev/null 2>"$tmp/w.busy.err"
status=$?
set -e
[[ $status -ne 0 ]] || fail "second compose instance should fail"
grep -q 'already in use' "$tmp/w.busy.err" || fail "busy error missing"
grep -q -- '--name' "$tmp/w.busy.err" || fail "busy error should suggest --name"
if grep -q 'DOCKER: rm\|DOCKER: compose .* up\|AGENT_EXEC' "$tmp/state/log"; then
	fail "busy run touched the existing instance"
fi
rm -f "$tmp/state/created" "$tmp/state/labels" "$tmp/state/compose_project"

# stale directory at the env-file path (Docker-created bind source) is replaced
lab_hash=$(printf '%s' "$fixtures/labvm" | sha256sum | cut -c1-10)
env_host="$tmp/cache/ai-agent/devcontainer-runner/projects/pi-stubbed-$lab_hash/agent-entrypoint.env"
mkdir -p "$env_host"
: >"$tmp/state/log"
rm -f "$tmp/state/created" "$tmp/state/labels" "$tmp/state/compose_project"
run_wrapper labvm -- pi --version >/dev/null 2>"$tmp/w.err.stale" || {
	cat "$tmp/w.err.stale" >&2
	fail "stale env-file directory broke the run"
}
[[ -d "$env_host" ]] && fail "stale env-file directory was not replaced"

# DEBUG=1 enables the verbose devcontainer log
: >"$tmp/state/log"
rm -f "$tmp/state/created" "$tmp/state/labels" "$tmp/state/compose_project"
DEBUG=1 run_wrapper labvm -- pi --version >/dev/null 2>"$tmp/w.err.debug" || {
	cat "$tmp/w.err.debug" >&2
	fail "DEBUG compose wrapper run failed"
}
grep -q 'Start: Run: docker compose' "$tmp/w.err.debug" \
	|| fail "DEBUG=1 did not enable verbose devcontainer logs"

# exit code propagation
: >"$tmp/state/log"
rm -f "$tmp/state/created" "$tmp/state/labels" "$tmp/state/compose_project"
set +e
TEST_EXEC_STATUS=7 run_wrapper labvm -- pi >/dev/null 2>&1
status=$?
set -e
[[ $status -eq 7 ]] || fail "exec exit code not propagated (got $status)"

# entrypoint-base must return cleanly when called without args (devcontainer
# feature entrypoint startup hook; gosu with no command would print usage/exit 1)
printf 'AGENT_USER=agent\n' >"$tmp/ep-uid.sh"
sed "s#/usr/local/bin/ct-set-agent-uid.sh#$tmp/ep-uid.sh#" "$root/base/scripts/entrypoint-base.sh" >"$tmp/ep.sh"
bash "$tmp/ep.sh" || fail "entrypoint-base.sh failed with no args"

# non-devcontainer (bash) container name uses the same ai-ag-<wrapper>- prefix
mkdir -p "$tmp/simple-bin"
cat >"$tmp/simple-bin/docker" <<'EOF'
#!/bin/bash
printf 'DOCKER: %s\n' "$*" >>"$STUB_LOG"
exit 0
EOF
chmod +x "$tmp/simple-bin/docker"
: >"$tmp/simple.log"
(
	cd "$tmp/home/work/myproj"
	HOME="$tmp/home" PATH="$tmp/simple-bin:$PATH" STUB_LOG="$tmp/simple.log" \
		AGENT_DEVCONTAINER=0 "$root/pi/pi-agent.sh" --cmd -- pi >/dev/null 2>&1
)
grep -q 'DOCKER: run .*--name ai-ag-pi-work-myproj-pi' "$tmp/simple.log" \
	|| fail "non-devcontainer container name missing ai-ag prefix"

# opt-out + help
(
	cd "$fixtures/plain"
	AGENT_DEVCONTAINER=0 PATH="$tmp/stub/bin:$PATH" STUB_DIR="$tmp/state" HOME="$tmp/home" \
		"$root/pi/pi-agent.sh" --help >/dev/null
)
