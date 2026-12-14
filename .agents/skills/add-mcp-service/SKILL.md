---
name: add-mcp-service
description: Add a long-running MCP server (or other sidecar) to this stack as a Docker Compose service on ai-agents-net, and register it in the agent harness configs. Use when adding a new MCP endpoint, search/scrape backend, or any container service the agents should reach over the network.
---

# Add an MCP service

A **service** is a container reachable by name on `ai-agents-net` (searxng,
mcp-searxng, scrapling). This is the opposite of an in-image **addon** — for a
CLI/tool baked into the image use `.agents/skills/add-container-addon/`.

## 1. Create `mcp-servers/<name>/compose.yml`

Start from `mcp-servers/searxng/compose.yml`:

```yaml
name: ai-<name>

services:
  <svc>:
    container_name: ai-<name>-<svc>   # stable DNS name on the network
    image: upstream/<image>:latest    # or build: with a Dockerfile here
    restart: always
    stdin_open: true                  # needed by some MCP servers
    env_file: .env                    # git-ignored; commit env.sample if useful
    environment:
      - SOME_URL=${SOME_URL:-http://ai-<other>:8080}
    ports:                            # only if a human/IDE must reach it
      - ${<NAME>_HOST_BIND:+${<NAME>_HOST_BIND}:}${<NAME>_HOST_PORT:-11480}:8080
    networks:
      - backend
      - ai-agents

networks:
  backend:
  ai-agents:
    name: ai-agents-net
    driver: bridge
    driver_opts:
      com.docker.network.bridge.host_binding_ipv4: "127.0.0.1"
      com.docker.network.bridge.name: "d-ai-net"
```

Rules:
- **Join `ai-agents-net`** with exactly that network block, or agents can't
  resolve the container. `127.0.0.1` bind + `d-ai-net` are deliberate.
- Use a distinct `container_name`; agents reference it as a hostname.
- `restart: always` — services are expected to be up before an agent starts;
  wrappers do not start compose stacks.
- Keep secrets out of tracked files: `env_file: .env` (`.gitignore` covers
  `.env`). Commit an `env.sample` with placeholders when the vars matter.
- Publish ports only for debugging/IDE use, and default the bind to
  `127.0.0.1` (the `${VAR:+${VAR}:}` pattern above makes it optional).
- If a service needs its own image/config, mirror `mcp-servers/searxng/`:
  `Dockerfile.<name>`, `config/` (read-only mount), `scripts/` (entrypoint).
  Never write a secret into a tracked `config/` file; searxng generates and
  merges one at runtime (`scripts/new-entrypoint.sh` + `merge_settings.py`).
- Keep the compose project name unique (`name: ai-<name>`).

## 2. Include it in the MCP stack

`mcp-servers/mcp-all.compose.yml`:

```yaml
include:
  - <name>/compose.yml
```

That is the only wiring needed: the root `compose.yml` (driven by `make up`)
includes `mcp-all.compose.yml`. Don't edit it unless you are adding a service
that must *not* live in the MCP stack.

## 3. Register it in the harness configs

Each harness has its own file — nothing is shared automatically.

| Harness | File | Snippet |
|---|---|---|
| pi | `pi/config-pi/mcp.json` | `"<name>": {"url": "http://ai-<name>-<svc>:<port>/mcp"}` |
| goose | `goose/config/config.yaml` | under `extensions:` |
| omp | `pi/config-omp/config.yml` | native keys (e.g. `searxng.endpoint`) |

The ports are the **container-internal** ones, not the host-published ones. Live
examples: search MCP `http://ai-searxng-mcp:8080/mcp`, scrapling
`http://ai-scrapling-mcp:8000/mcp`, searxng core (omp's native search)
`http://ai-searxng-core:8080`, host-published default `127.0.0.1:11480`.

goose form:

```yaml
extensions:
  <name>-mcp:
    enabled: true
    type: streamable_http
    name: <name>-mcp
    description: <what it is>
    uri: http://ai-<name>-<svc>:<port>/mcp
    envs: {}
    env_keys: []
    headers: {}
    timeout: 300
    socket: null
    bundled: null
```

If a harness has variants (`pi/config-omp`, ...), decide which of them the
service belongs in (a minimal variant may intentionally ship almost nothing).

## 4. Verify

```bash
cd /home/niflo/Documents/Personal/Containers/ai
make up STACK=mcp                             # starts MCP services only
docker compose -f compose.yml config -q       # syntax
docker ps --filter name=ai-<name>
docker logs ai-<name>-<svc>
# reachability from an agent container / from the host:
docker run --rm --network ai-agents-net curlimages/curl -sS http://ai-<name>-<svc>:<port>/mcp
curl -sS http://127.0.0.1:${<NAME>_HOST_PORT:-11480}/
./pi/pi-agent.sh --cmd bash -c 'curl -sS http://ai-<name>-<svc>:<port>/mcp'
make lint
```

Then start the harness (`pi`, `goose`) and confirm the MCP tool appears. For pi,
`/mcp` (or the extension status line) shows connected servers.

## Gotchas

- Container name ≠ compose service name: DNS uses `container_name`.
- A container started before the network exists will not join it; wrappers run
  `docker network create ... || true` at start, so order doesn't matter after
  the first run.
- Don't add `depends_on` across compose files that don't share a project —
  use the shared network instead.
- The whole stack (inference engine + MCP) is `make up`; the engine is added
  via `-f engine/$(ENGINE)/...` and `make up STACK=mcp` skips it. Keep both
  working when adding includes.
