---
name: debug-container-run
description: Diagnose a failing agent container run, image build, devcontainer build, or MCP connectivity problem in this stack. Use when an agent wrapper exits early, an image won't build, a tool is missing inside the container, the user/UID is wrong, or an MCP service is unreachable.
---

# Debug a container run

Work from the outermost layer in: wrapper vars → docker run line → entrypoint/user
→ image contents → network/MCP. Read `.agents/AGENTS.md` for the architecture.

## 1. See the exact docker command

```bash
DEBUG=1 ./pi/pi-agent.sh --cmd bash
DEBUG=1 ./pi/pi-agent.sh --cmd bash -c 'command -v pi && id'
```

`DEBUG=1` makes `agent_run` print the `docker run` line — it **then runs it**
anyway (there is no dry-run mode; `--help` only prints the wrapper's help, and
only after `agent_setup`). `DEBUG` is also forwarded into the container
(`-e DEBUG=1`), so the entrypoint and `ct-set-agent-uid.sh` log what they do.
Inspect `NAME`, mounts, `-e AGENT_UID/GID`, `--entrypoint`, and whether
`$agent_home/.env` is present.

Common wrapper-level causes:
- project name is the last 3 path components (outside `$HOME` uses the absolute path; `$HOME`/`/` fall back to `NAME=unknown`, pass `--name`).
- `DOCKER_ENV` points at a missing file → env vars silently absent
  (defaults: `~/.config/<dir>/.env`).
- `cmd_args` parsed wrong: everything after `--` goes to the command, `--cmd`
  discards the default command.

## 2. Image build failures

```bash
make -C pi V=1                 # plain buildx progress
make -C pi FORCE=1             # --no-cache
make -C pi PULL=1              # refresh base
```

The pi/goose images install via the shared feature; look for
`[agent feature]`, `[<harness> harness]`, `[agent feature] MCP/tool addon:`
lines. Addon failures usually mean: network/curl, wrong arch, or a tool needing
a package that only `install-base.sh full` provides.

Check contents without rebuilding:

```bash
docker run --rm personal/ai-ag-pi bash -lc 'command -v pi cymbal; pi --version'
docker image inspect personal/ai-ag-pi --format '{{json .Config.Env}}'
```

## 3. Devcontainer runs

```bash
AGENT_DEVCONTAINER=0 ./pi/pi-agent.sh   # bypass: use the stock image
DC_AGENT_DRY_RUN=1 ./pi/pi-agent.sh     # print overlay/mounts/exec JSON (needs the wrapper env; see tests)
DEBUG=1 ./pi/pi-agent.sh                # verbose launch + docker exec line
ls ~/.cache/ai-agent/devcontainer-runner/
cat ~/.cache/ai-agent/devcontainer-runner/projects/<proj>/devcontainer.json
cat ~/.cache/ai-agent/devcontainer-runner/projects/<proj>/agent-compose.yml   # compose projects
```

The runner (`base/devcontainer/runner/`) downloads the pinned `devcontainers/cli`
source tarball (curl + sha256) and bundles it into
`${XDG_CACHE_HOME:-$HOME/.cache}/ai-agent/devcontainer-runner/runner.cjs`
(`npm ci` uses registry packages only):
- build failures: see `.../build.log`; rebuild with `base/devcontainer/runner/build.sh`;
- overlay project cache: `.../projects/<harness>-<NAME>-<hash>/` (overlay
  devcontainer.json, agent-compose.yml, agent-entrypoint.env, CLI-generated
  docker-compose overrides under `docker-compose/`);
- feature dir: `.../features/<harness>-<hash>/`.

Upstream command details are logged on stderr (docker compose build/up,
docker run/exec). On failure, DEBUG=1 also prints the original container error.

## 4. User / UID / entrypoint problems

```bash
docker run --rm personal/ai-ag-pi id            # should NOT be root
docker run --rm personal/ai-ag-pi --root-shell   # wrapper flag, if via agent_run
./pi/pi-agent.sh --root-shell                   # root shell, bypasses gosu
./pi/pi-agent.sh --sudo                         # passwordless sudo for agent
```

- `agent` is UID/GID 1234 in the image; `AGENT_UID/AGENT_GID` from the host are
  applied at start, then `gosu` drops privileges. A `remoteUser` that doesn't
  exist falls back to `agent` (`DEBUG=1` is forwarded into the container, so
  `ct-set-agent-uid.sh` prints why).
- `HOME=/home/<DOCKER_USERNAME>` (default `/home/agent`); mounted config dirs
  are chowned by the runner (may call `sudo chown`) when under `$HOME`.
- Files created as root inside bind mounts mean the UID mapping didn't run —
  check `ct-set-agent-uid.sh` executed (i.e. the entrypoint wasn't overridden).
- Devcontainer runs: compose containers are additionally attached to
  `ai-agents-net`; `AGENT_DEVCONTAINER_KEEP=1` keeps the container(s) for
  inspection, otherwise they are removed in a cleanup trap.

## 5. MCP / service connectivity

```bash
docker network inspect ai-agents-net --format '{{range .Containers}}{{.Name}} {{end}}'
docker ps --format '{{.Names}}\t{{.Status}}' | grep '^ai-'
docker logs --tail 50 ai-searxng-mcp
# from inside an agent container (same network):
./pi/pi-agent.sh --cmd bash -c 'curl -sS -m5 http://ai-searxng-mcp:8080/mcp | head -c 200'
# from the host (published ports only):
curl -sS http://127.0.0.1:11480/            # searxng core
curl -sS http://127.0.0.1:11444/health      # llama server
```

- Containers resolve each other by **container_name**, not compose service name.
- `host.docker.internal` is added by `agent_run` (host-gateway). It works even
  though the network bridge binds `127.0.0.1`.
- A service started before the network existed: `docker compose -f compose.yml
  up -d --force-recreate <svc>` (llama.cpp needs `-f
  engine/llama.cpp/llama.cpp.compose.yml` too, as `make up` does).
- omp variants use a different config file; a missing MCP entry there is a
  config problem, not a network one.

## 6. Lint / repo checks

```bash
make lint                 # shellcheck + YAML/JSON syntax
./scripts/lint.sh sh
./scripts/lint.sh config  # needs jq + python3-yaml
shellcheck -x path/to/script.sh
```

`_experiments/` is intentionally excluded from lint and from the stack.

## Reporting a fix

State the layer that broke (wrapper var, docker run arg, image layer, entrypoint,
network/config) and the one-line change that fixes it. If the root cause is a
missing capability (e.g. a new devcontainer variable, a new addon path), follow
the matching skill: `add-harness`, `add-mcp-service`, `add-container-addon`,
`sync-devcontainer-feature`.
