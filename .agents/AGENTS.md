# Agent notes: containerized AI/LLM stack

Personal, containerized AI coding stack. Three independent layers that meet at one
Docker network:

1. **base** — Debian base image + shared devcontainer feature + agent runner.
2. **harnesses** — per-CLI containers/wrappers (`pi`, `goose`), each with configs,
   a Dockerfile and a devcontainer installer.
3. **MCP services / addons** — either long-running compose services (searxng,
   scrapling) or CLI tools baked into the images (cymbal/code-indexing).
4. **inference engine** (`ENGINE` knob: `llama.cpp` default, or `strata`) — local
   OpenAI-compatible model server (`host.docker.internal:11444`).

```
host                          docker
────────────────────────────────────────────────────────────────────
make docker_* ──> image personal/ai-ag-<harness>       [base layer]
                        │
pi-agent.sh ──> agent_run ──> docker run ──┐
goose-agent.sh ────────────────────────────┤
                                           ├─ network ai-agents-net (d-ai-net)
make up ──> compose.yml ── searxng/mcp-scrapling ─┤
                        └─ model server (via -f) ┘
```

Everything is **Debian-based**, **root-at-build / `agent`-at-runtime**, and
**local images only** (nothing is published).

## Layout

| Path | What |
|---|---|
| `base/Dockerfile.base` | base image `personal/ai-ag-base` (calls `install-base.sh full`) |
| `base/scripts/install-base.sh` | shared apt/toolchain install (`full` \| `minimal`) |
| `base/scripts/entrypoint-base.sh` | runtime entrypoint: UID fixup, gosu, optional chain |
| `base/scripts/ct-set-agent-uid.sh` | maps `AGENT_UID`/`AGENT_GID`/`AGENT_USER`, optional sudo |
| `base/agent-run.sh` | shared `docker run` driver sourced by every wrapper |
| `base/docker-helpers.sh` | volume mapping, project-name derivation, `DOCKER_USERNAME` |
| `base/devcontainer/run.sh` | `dc_agent_setup`: detect a project's `.devcontainer` (opt-out via `AGENT_DEVCONTAINER=0`), resolve `remoteUser` |
| `base/devcontainer/runner/` | TS devcontainer runner: bundles pinned `devcontainers/cli` source (programmatic `launch()`), handles Dockerfile + compose projects; built on demand into `~/.cache/ai-agent/devcontainer-runner/` |
| `base/devcontainer/feature/` | the actual devcontainer feature (install.sh + metadata) |
| `base/_docker_lib.mk` | `add_docker_target` / buildx macros used by every Makefile |
| `pi/` | pi harness: Dockerfile, Makefile, `pi-agent.sh`, `devcontainer/harness.sh`, `config-*` |
| `goose/` | goose harness: same shape, single variant |
| `mcp-servers/` | addons (`*/install.sh`) and services (`*/compose.yml`) |
| `engine/<name>/` | inference engines (`ENGINE` knob): Makefile + `<name>.compose.yml`; `llama.cpp/` = source-built vulkan/rocm/cuda + model presets, `strata/` = prebuilt ghcr images (cuda/rocm/sycl), `ssh-forward/` = pseudo-engine forwarding a remote llama.cpp server via `ssh -N -L` |
| `scripts/lint.sh` | shellcheck + YAML/JSON syntax (`make lint`) |
| `_experiments/` | git-ignored scratch, never linted, not part of the stack |

## Invariants

- **Image names**: `personal/ai-ag-base`, `personal/ai-ag-pi`, `-pi-omp`,
  `personal/ai-ag-goose`, `personal/llama.cpp-<gpu>`; Strata uses the upstream
  prebuilt images `ghcr.io/niko1221/strata:<version>-<flavor>`.
  `personal/` comes from `IMAGE_PREFIX` (default in `_docker_lib.mk`, overridable
  in `config.local.mk`).
- **Network**: `ai-agents-net`, bridge name `d-ai-net`. Wrappers create it; every
  compose file that must be reachable by agents declares the same network block
  (`name: ai-agents-net`). Services are reached by **container name**
  (`http://ai-searxng-mcp:8080/mcp`), never via the host.
- **Host reachability**: `--add-host=host.docker.internal:host-gateway` is added
  by `agent_run`; the model server binds `0.0.0.0` inside its container (the
  published host bind is the engine's `*_HOST_BIND`, set to `0.0.0.0` locally).
- **Two config layers per harness**: image (tools/CLIs) and `~/.config/<dir>`
  (bind-mounted, edited on the host). Never bake user config into images.
- **Workdir is mounted 1:1** (`host:/abs/same/path`) so paths in prompts/tools
  stay valid; agent homes additionally map `$HOME/.config/...` → `/home/<user>/...`.
- **Local overrides** go in `config.local.mk` (git-ignored via `*.local.*`), not
  in tracked Makefiles. `config.sample.mk` documents the knobs.
- **Secrets** in `.env` files (git-ignored): `$agent_home/.env` for wrappers
  (`~/.config/pi-agent/.env`), per-service `.env` for compose.
- **Shell style**: `#!/bin/bash`, `set -eo pipefail`, **tabs**, short comments
  explaining *why*, `shellcheck`-clean (`disable=SC1090,SC1091` only, see
  `.shellcheckrc`). Keep functions small and prefixed per area (`dc_*`, `docker_*`,
  `agent_*`).
- **Verify before finishing**: `make lint` (or `./scripts/lint.sh sh|config`).
  Needs `shellcheck`, `jq`, `python3-yaml`.

## Layer 1: base

`agent-run.sh` is the contract. A wrapper only sets variables, then calls
`agent_run "$@"`:

| Var | Meaning |
|---|---|
| `agent_name` | container prefix + help text (`pi`, `goose`) |
| `agent_image` | image to run |
| `agent_cmd` | default command array |
| `agent_home` | config dir; default location of `$agent_home/.env` |
| `agent_volumes` | host dirs mounted at the same container path |
| `agent_env` | extra `-e VAR=value` pairs |
| `agent_usage` | extra `--help` lines |
| `agent_setup()` | optional hook: runs **after** `WORKDIR`/`NAME`/`DOCKER_USERNAME` are set, **before** arg parsing; use it to build a project image / mutate `DOCKER_ARGS` |

`agent_run` adds: `--rm --init`, memory/CPU caps (`AGENT_MEMORY=4g`,
`AGENT_CPUS=4`), `AGENT_NET`, `AGENT_UID/GID`, `SUDO`, env-file, workdir mount,
`-t` when stdin is a TTY. `AGENT_*` env vars are documented in `--help`.

The entrypoint (`entrypoint-base.sh`) sources `ct-set-agent-uid.sh`, then
`gosu`s to `AGENT_USER` (default `agent`), chaining the image's original
entrypoint via `AGENT_ORIG_ENTRYPOINT` when set. `--root-shell` bypasses gosu;
`--sudo` (wrapper flag → `SUDO=1`) grants passwordless sudo.

## Layer 2: harnesses

Anatomy (`pi/` is the reference, `goose/` the minimal one):

```
<harness>/
├── Dockerfile               # FROM personal/ai-ag-base + shared feature install
├── Makefile                 # docker_<name> target vars, add_docker_target
├── <harness>-agent.sh       # wrapper: agent_* vars + agent_run "$@"
├── devcontainer/harness.sh  # install_harness(): CLI into /usr/local/bin (build time)
└── config-*/ or config/     # bind-mounted user config, installed via `make install`
```

- Dockerfiles **reuse the devcontainer feature** instead of duplicating setup:
  `COPY devcontainer/harness.sh`, `COPY --from=agent-base devcontainer/feature/install.sh`,
  then run it with `AGENT_BASE_INSTALLED=1` (base deps already present) and
  `--mount=from=mcp-addons` (addons' `install.sh`).
- **pi variants**: `PI_CFG=pi|omp` selects the image (`ai-ag-pi[-suffix]`),
  the command (`pi`/`omp`), the config dir (`~/.config/pi-agent[-suffix]`) and
  the `config-<variant>/` directory.
  `make -C pi install` rsyncs `config-<PI_CFG>/` and merges `settings.tpl.json`
  into the runtime `settings.json` via `jq -s '.[0] * .[1]'`, then writes
  `~/.config/pi-agent-default.env` (`PI_CFG=...`) and symlinks the wrapper into
  `~/.local/bin/`.
  Note: `install` assumes a `settings.tpl.json`; `config-omp/` doesn't ship one.
- **goose**: image and devcontainer both install the official **prebuilt** CLI
  through `goose/devcontainer/harness.sh` (no source build); the version is
  pinned once, as `GOOSE_VERSION` in that file — bump it there only.
- Harness CLIs install to `/usr/local/bin` (or `BUN_INSTALL=/usr/local`) so the
  `agent` user finds them without extra PATH work. PATH additions live in the
  feature's `containerEnv` and the Dockerfile `ENV`.

## Layer 3: MCP services vs addons

Two different things, two different mechanisms:

| | compose **service** | in-image **addon** |
|---|---|---|
| Example | `mcp-servers/searxng/` (searxng + mcp-searxng + scrapling) | `mcp-servers/code-indexing/` (cymbal) |
| Runs | separate container(s), `restart: always` | CLI inside the agent image |
| Wiring | `mcp-servers/mcp-all.compose.yml` → root `compose.yml` | `<addon>/install.sh`, injected as `--build-context mcp-addons` and by the devcontainer feature |
| Config | each harness' MCP config points at `http://<container>:<port>/...` | usually none; tool is on PATH |
| Disabled example | — | `mcp-servers/ketch/install.disable.sh` (rename to enable) |

Harness MCP config locations:

| Harness | File | Style |
|---|---|---|
| pi | `pi/config-pi/mcp.json` | `{"mcpServers": {"name": {"url": ...}}}` |
| goose | `goose/config/config.yaml` → `extensions.<name>` | `type: streamable_http`, `uri: ...` |
| omp | `pi/config-omp/config.yml` | native config (searxng endpoint, not MCP JSON) |

`mcp-servers/searxng/` is more than a service: it builds a custom SearXNG image
whose entrypoint (`scripts/new-entrypoint.sh`) splits secrets out of the user
`config/settings.yml` and merges them via `scripts/merge_settings.py`, so the
tracked config never contains a secret key. Keep that property.

## Inference engines (`engine/`)

- `ENGINE` (top-level Makefile / `config.local.mk`, default `llama.cpp`)
  selects the engine dir: `make docker_engine` builds/pulls it
  (`-C engine/$(ENGINE)`, default target), `make up` adds
  `engine/$(ENGINE)/$(ENGINE).compose.yml` via `-f` (only when `STACK=all`).
  Engine contract: a Makefile whose default target provides the image + a
  `<ENGINE>.compose.yml`, optionally an `engine.mk` fragment with defaults/
  exports (the top-level Makefile `-include`s `engine/$(ENGINE)/engine.mk`
  after `config.local.mk`). Since the compose entry is passed via `-f` from the
  repo root, paths inside it are project-dir (repo-root) relative; use `include`
  for sibling files so their own relative paths resolve against the engine dir
  (e.g. the llama.cpp `./config/` volume).
- `GPU_PLATFORM` (in `config.local.mk`/`config.sample.mk`: `vulkan` default,
  `rocm`/`cuda`) selects both the built image (`make docker_engine`) and the
  compose variant read by `make up` — one knob, no drift. The top-level Makefile
  includes `config.local.mk` and **exports** `GPU_PLATFORM`; compose reads it
  from the environment (shell env wins over `engine/llama.cpp/.env`).
- `engine/llama.cpp/llama.cpp.compose.yml` includes `llamacpp-${GPU_PLATFORM}.compose.yml`;
  the Makefile's `-f` choice does the gating (no compose profile), so
  `make up STACK=mcp` starts only the MCP services. `make down` runs with
  `--remove-orphans`, so it clears engine containers even after `ENGINE`
  changed (`--remove-orphans` on `up` would auto-replace a running engine
  on switch, if ever wanted).
- Runtime knobs (`LLAMA_HOST_MODELS_DIR`, `LLAMA_HOST_BIND/PORT`,
  `SEARXNG_HOST_BIND/PORT`) are Makefile variables (defaults in the top-level
  `Makefile`, per-machine in `config.local.mk`) **exported** to compose; no
  `.env` needed for them. Secrets stay in per-service `.env` (`searxng`).
- Models are selected via `--models-preset /etc/llamacpp/models_<gpu>.ini`.
- `engine/strata/` pulls prebuilt images (`docker pull`, no build) for flavors
  `cuda13|cuda12|rocm-gfx110x|rocm-gfx120x|rocm-gfx1151|sycl`; no Vulkan
  backend. `STRATA_CUDA_FLAVOR` picks cuda13/cuda12, `STRATA_ROCM_FLAVOR`
  derives from `GPU_ROCM_GFX` (gfx1100/1101/1102→gfx110x, gfx1200/1201→gfx120x,
  gfx1151→gfx1151). Its `engine.mk` exports `STRATA_*` knobs (defaults mirror
  `LLAMA_*` / `SEARXNG_*`); container publishes `STRATA_HOST_PORT` to internal
  8080, stores state in pinned volume `ai-strata-data`, mounts `${STRATA_MODELS_DIR}`
  at `/models:ro` (`STRATA_MODEL_PATH` selects files). Strata always needs an
  API key; default `STRATA_API_KEY=unused` matches the harnesses' `apiKey`.
  `STRATA_ARGS` (space-separated) passes raw args to `strata launch` through
  `engine/strata/entrypoint.sh`; when set, the `CONTEXT`/`MODEL`/... settings
  env vars are bypassed (the stock entrypoint ignores positional args).
- `engine/ssh-forward/` is a pseudo-engine: no image to build/pull (`make
  docker_engine` only validates `SSH_FORWARD_TARGET`), the compose service runs
  `ssh -N -L bind:local:remote:remote_port target` on `personal/ai-ag-base`
  (openssh-client) with `network_mode: host`, so the port binds the host
  directly and the service is not on `ai-agents-net`. Its `engine.mk` exports
  `SSH_FORWARD_*` knobs (target, local/remote host+port defaulting to
  `LLAMA_HOST_*`, user, ssh port, identity file, ssh dir mounted read-only at
  `/home/agent/.ssh`, `ssh -o` options, raw extra args); `entrypoint.sh` builds
  the `ssh` invocation from them. Key-only auth (BatchMode): the host's
  `~/.ssh` must already authenticate to the target. `make logs` still works;
  `make tool` is meaningless for this engine.

## Top-level make targets

| Target | Effect |
|---|---|
| `make docker_base` | base image |
| `make docker_pi` / `docker_goose` | harness images |
| `make docker_all` | base + goose + pi (no llama.cpp) |
| `make docker_engine` | build/pull image for `ENGINE` on `GPU_PLATFORM` |
| `make up` / `make down` | root `compose.yml` stack (`STACK=all\|mcp`) |
| `make -C pi install` / `make install_all` | install configs + wrapper symlinks |
| `make lint` | shellcheck + config syntax |

## Where to look next

| Task | Skill |
|---|---|
| add a harness / variant | `.agents/skills/add-harness/` |
| add an MCP service (compose) | `.agents/skills/add-mcp-service/` |
| add an in-image tool/addon | `.agents/skills/add-container-addon/` |
| touch the shared devcontainer feature | `.agents/skills/sync-devcontainer-feature/` |
| debug a run / devcontainer build | `.agents/skills/debug-container-run/` |

## Non-obvious gotchas

- Both harness images install **every** `mcp-servers/*/install.sh` through the
  shared feature (pi and goose Dockerfiles mount `mcp-addons` and run
  `install-devcontainer.sh`). A Dockerfile that does *not* use the feature has
  to add its own `RUN` — and must not mask failures with `|| true`.
- The devcontainer path always installs **all** addons (the feature loops over
  `mcp-addons/*/`).
- Devcontainer builds are Debian-only; `install-base.sh` aborts without `apt-get`.
- Devcontainer projects are run by `base/devcontainer/runner/` (TS, bundled
  with a pinned `devcontainers/cli` source tarball fetched by `curl` + sha256;
  first build also needs `npm`, registry packages only). It uses upstream
  `launch()` for image/Dockerfile **and** `dockerComposeFile` projects
  (multi-container compose included), overlaying our feature + agent env into a
  config in the cache; the real project is never copied or modified.
- The runner has two small build-time source patches (`build.mjs`): local
  devcontainer features may be an absolute path (our feature dir lives in the
  cache, not in the project's `.devcontainer/`), and the built image is named
  `<image-prefix>/ai-ag-<harness>-<NAME>` (old scheme, from
  `DC_AGENT_IMAGE_NAME`) instead of upstream `vsc-<basename>-<hash>`. Upstream
  version/checksum pins in `build.sh`; bump there and keep the patch assertions
  working.
- Concurrent runs from the same project must use distinct `--name` values:
  the runner refuses to start when a running container already uses the
  derived compose project / container name (instead of letting upstream
  replace it), and points at `--name <other>` in the error.
- Devcontainer runs are ephemeral: containers are removed after the agent
  exits (`AGENT_DEVCONTAINER_KEEP=1` keeps them). Compose project names are
  prefixed (`<wrapper>-<NAME>`) so cleanup cannot touch a user's own compose
  stack. Lifecycle `postCreateCommand`-style hooks are skipped by default
  (`AGENT_DEVCONTAINER_POST_CREATE=1` enables them).
- `AGENT_DEVCONTAINER=0` (legacy: `PI_DEVCONTAINER=0`) opts out of the
  `.devcontainer` path and uses the stock image.
- Project/container/image names come from the cwd path: last 3 path
  components, lowercased, dash-joined, each truncated to 7 chars
  (`~/Didactic/ISC/vm` → `didacti-isc-vm`, `~/work/myproj` → `work-myproj`,
  `/opt/a/proj` → `opt-a-proj`). `$HOME` is stripped when inside it; outside
  `$HOME` the absolute path is used. The `ai-ag-<wrapper>-<slug>` prefix is
  used for the container name (non-dev + single-container devcontainer), the
  compose project (`name:` in `agent-compose.yml`, which prefixes all
  compose-generated containers/volumes/networks; no hardcoded names) and the
  devcontainer image (`personal/ai-ag-<wrapper>-<slug>`). `$HOME` itself / `/`
  fall back to `unknown` (pass `--name`). Implemented in
  `base/docker-helpers.sh` (bash) and the runner's `getProjectName()` — keep
  them in sync.
- `run.sh` (remoteUser lookup) still strips only full-line `//` JSONC comments
  via `sed`; the runner parses full JSONC with `jsonc-parser`.
- Images are built locally; there is no registry to pull from.
