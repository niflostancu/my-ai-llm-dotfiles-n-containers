#!/bin/bash
# Dry-run tests (no docker): overlay, mounts, env file, feature dir.
# shellcheck disable=SC2034,SC2154 # globals from test-runner.sh/lib.sh and sourced fragments
# compose project (labvm fixture)
mkdir -p "$tmp/home" "$tmp/vol"
labvm=$(
	TEST_DOCKER_ENV="$tmp/test.env" run_dry labvm --sudo --name test \
		-v "$tmp/vol:/cache:ro" -v 'namedvol:/data'
)
echo "$labvm" | assert_py "
assert d['compose'] is True
assert d['projectName'] == 'ai-ag-pi-test'
assert d['imageName'] == 'personal/ai-ag-pi-test'
ov = d['overlay']
assert ov['service'] == 'dev'
assert ov['containerUser'] == 'root'
assert ov['remoteUser'] == 'agent'
assert ov['containerEnv']['AGENT_USER'] == 'agent'
assert ov['containerEnv']['SUDO'] == '1'
assert ov['containerEnv']['HOME'] == '/home/agent'
w = '$fixtures/labvm'
assert ov['dockerComposeFile'][0] == w + '/.devcontainer/docker-compose.yml'
assert ov['dockerComposeFile'][1].endswith('/agent-compose.yml')
assert d['mounts'][0] == {'type': 'bind', 'source': w, 'target': w}
assert {'type': 'bind', 'source': '$tmp/vol', 'target': '/cache'} in d['mounts']
assert {'type': 'volume', 'source': 'namedvol', 'target': '/data'} in d['mounts']
assert any(m['target'] == '/tmp/agent-entrypoint.env' for m in d['mounts'])
ex = ' '.join(d['exec'])
assert '-u root' in ex and '-w ' + w in ex
assert '/bin/sh -c . /tmp/agent-entrypoint.env; exec /usr/local/bin/agent-entrypoint.sh \"\$@\"' in ex
assert ' --root-shell' not in ex  # default cmd
assert 'SUDO=1' in ex
assert 'abc\$123' not in ex  # secrets stay in the mounted env file
assert not any('SECRET=' in a for a in d['exec'])
"
envfile=$(echo "$labvm" | python3 -c 'import json,sys; print(json.load(sys.stdin)["envFile"])')
grep -q "^export SECRET='abc\$123'$" "$envfile" || fail "env file missing/incorrect SECRET"
grep -q "^export QUOTED='it'\"'\"'s fine'$" "$envfile" || fail "env file quoting wrong"
grep -q 'mem_limit: 4g' "$(dirname "$(echo "$labvm" | python3 -c 'import json,sys; print(json.load(sys.stdin)["overlayFile"])')")/agent-compose.yml" \
	|| fail "compose override missing mem_limit"
compose_yml=$(dirname "$(echo "$labvm" | python3 -c 'import json,sys; print(json.load(sys.stdin)["overlayFile"])')")/agent-compose.yml
grep -q '^name: ai-ag-pi-test$' "$compose_yml" || fail "compose override missing top-level name"
grep -q '^    image: personal/ai-ag-pi-test$' "$compose_yml" || fail "compose override missing agent image name"
grep -q 'container_name' "$compose_yml" && fail "compose override should not hardcode container_name"
grep -q 'host.docker.internal:host-gateway' "$(dirname "$(echo "$labvm" | python3 -c 'import json,sys; print(json.load(sys.stdin)["overlayFile"])')")/agent-compose.yml" \
	|| fail "compose override missing extra_hosts"
feat=$(echo "$labvm" | python3 -c 'import json,sys; print(json.load(sys.stdin)["featureDir"])')
for f in devcontainer-feature.json harness.sh install.sh scripts/entrypoint-base.sh \
	mcp-addons/code-indexing/install.sh; do
	[[ -f "$feat/$f" ]] || fail "feature dir missing $f"
done

# root-shell + name/cmd parsing
rootsh=$(run_dry labvm --root-shell)
echo "$rootsh" | assert_py "assert d['exec'][-1] == '--root-shell'"

# plain image project
plain=$(run_dry plain --cmd -- echo hi)
echo "$plain" | assert_py "
assert d['compose'] is False
assert d['containerName'] == 'ai-ag-pi-plain-echo'
assert d['imageName'] == 'personal/ai-ag-pi-plain'
ov = d['overlay']
w = '$fixtures/plain'
assert ov['workspaceFolder'] == w
assert ov['workspaceMount'] == 'type=bind,source=' + w + ',target=' + w
ra = ov['runArgs']
assert '--device' in ra and '/dev/kvm' in ra
assert ra[ra.index('--name') + 1] == 'ai-ag-pi-plain-echo'
assert '--network' in ra and 'ai-agents-net' in ra
assert '--add-host=host.docker.internal:host-gateway' in ra
assert '--memory=4g' in ra and '--cpus=4' in ra and '--init' in ra
assert d['exec'][-1] == 'hi'
"
