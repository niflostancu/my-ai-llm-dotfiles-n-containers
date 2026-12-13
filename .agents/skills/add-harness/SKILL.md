---
name: add-harness
description: Add a new agent CLI harness (opencode, claude, aider, ...) or a new variant of an existing one to this containerized AI stack. Use when asked to containerize another coding agent, add a wrapper/image/Makefile target, or support a new pi variant.
---

# Add a harness

Copy the shape of the smallest existing harness (`goose/`) unless you need
variants (`pi/`). A harness is: wrapper + Makefile + Dockerfile + devcontainer
installer + config dir. Read `.agents/AGENTS.md` first.

## 1. Wrapper `<harness>/<harness>-agent.sh`

The runner contract is in `base/agent-run.sh`'s header. Minimal, copy-adapt:

```bash
#!/bin/bash
# <Name> Agent (containerized using Docker) -- driven by base/agent-run.sh
# shellcheck disable=SC2034
set -eo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "$(realpath -e "${BASH_SOURCE[0]}")")" &>/dev/null && pwd)
# shellcheck source=../base/agent-run.sh
source "$SCRIPT_DIR/../base/agent-run.sh"
# shellcheck source=../base/devcontainer/run.sh
source "$SCRIPT_DIR/../base/devcontainer/run.sh"

<H>_AGENT_DIR=${<H>_AGENT_DIR:-"<harness>"}

agent_name=<harness>
agent_image=${DOCKER_<H>_IMAGE:-"personal/ai-ag-<harness>"}
agent_home="$HOME/.config/${<H>_AGENT_DIR}"
agent_volumes=("$agent_home" "$HOME/.local/share/${<H>_AGENT_DIR}")
agent_env=()
agent_cmd=(<cli>)
agent_usage=(
	"  <H>_AGENT_DIR      Config dir under ~/.config (default: <harness>)"
	"  DOCKER_<H>_IMAGE   Docker image to run (default: $agent_image)"
)

# devcontainer project support (see base/devcontainer/run.sh)
agent_setup() {
	dc_agent_setup <harness> "$agent_image"
}

agent_run "$@"
```

Rules:
- `agent_cmd` must be an **array** (`(cli --flag)`); args parse into `cmd_args`.
- `agent_env` must exist before `agent_run` loops over it; if you populate it in
  `agent_setup`, declare it global there (`declare -ag agent_env`), like pi does.
- `agent_setup` runs after `DOCKER_USERNAME` is resolved, so you can use it.
- Variants: derive a suffix from a `<H>_CFG` var, use it for `agent_name`,
  `agent_image`, `agent_cmd` and the config dir, and export/read the choice from
  `~/.config/<harness>-default.env` (see `pi/pi-agent.sh` and pi's `install`).

## 2. Makefile

Reuse `_docker_lib.mk`; don't add `docker build` lines.

```makefile
IMAGE_PREFIX = personal/
docker_<h>-image-name = ai-ag-<harness>
docker_<h>-dockerfile = Dockerfile
docker_<h>-buildx-args = \
	--build-arg "BASE_IMAGE=$(IMAGE_PREFIX)ai-ag-base" \
	--build-context mcp-addons=../mcp-servers/ \
	--build-context agent-base=../base/

-include ../config.local.mk
include ../base/_docker_lib.mk

.PHONY: all install
all: docker_<h>_build

$(call add_docker_target,docker_<h>)
```

`add_docker_target` generates `docker_<h>_build` and sets `$(docker_<h>_image)`
(the same way `base/Makefile`'s `run_shell` uses `$(docker_base_image)`).
`VERSION`, `FORCE`, `PULL`, `PUSH`, `ALL`, `LOAD`, `DEBUG` work for free.

## 3. Dockerfile

Do not duplicate base setup or addon installs — reuse the shared feature:

```dockerfile
ARG BASE_IMAGE="personal/ai-ag-base"
FROM ${BASE_IMAGE}

WORKDIR /tmp

# reuse the shared devcontainer feature layer (harness CLI + MCP addons)
COPY --chmod=755 devcontainer/harness.sh /tmp/harness.sh
COPY --from=agent-base --chmod=755 devcontainer/feature/install.sh /tmp/install-devcontainer.sh
RUN --mount=from=mcp-addons,target=/tmp/mcp-addons \
	VARIANT=<harness> AGENT_BASE_INSTALLED=1 /tmp/install-devcontainer.sh \
    && find /tmp -mindepth 1 -maxdepth 1 ! -name mcp-addons -exec rm -rf {} +
```

`AGENT_BASE_INSTALLED=1` skips re-installing base deps; the mounted `mcp-addons`
context is what makes `mcp-addons/*/install.sh` work. That mount is
**read-only** — `rm -rf /tmp/*` fails on it (and `|| true` would hide it), hence
the `find` that skips `mcp-addons`.

## 4. `devcontainer/harness.sh`

Called by `base/devcontainer/feature/install.sh` as root, at build time, from
the staged feature dir. It must define `install_harness()` and install the CLI
into `/usr/local/bin` (pin a version; support `x86_64` + `aarch64`; fail with a
clear message otherwise).

```bash
#!/bin/bash
# <Name> harness installer for the shared agent devcontainer feature.
<H>_VERSION=${<H>_VERSION:-v1.2.3}

install_harness() {
	case "$(uname -m)" in
	x86_64) arch=x86_64 ;;
	aarch64 | arm64) arch=aarch64 ;;
	*) echo "[<harness> harness] unsupported arch: $(uname -m)" >&2; return 1 ;;
	esac
	# download to mktemp -d, install -m 0755 "$tmp/<cli>" /usr/local/bin/<cli>
}
```

- `VARIANT` is available; for a single-variant harness it equals the harness
  name — ignore it (goose does).
- Any **runtime** dependency (shared lib, tool) belongs in
  `base/scripts/install-base.sh` `MINIMAL_PACKAGES`, not here, so the base image
  and the devcontainer path stay consistent. Prefer static binaries.
- Pin the version in `harness.sh` only, as `<H>_VERSION=${<H>_VERSION:-v1.2.3}`
  (goose does): the same function installs the CLI for the harness image and for
  devcontainer builds, so a second pin in the Makefile/Dockerfile only drifts.

## 5. Wire it up at the top level

`Makefile`:

```makefile
docker_<harness>:
	$(MAKE) -C <harness>
```

and add it to `docker_all` if it belongs in the default build. Add an `install`
target that rsyncs `config/` to `~/.config/<dir>/` and symlinks the wrapper into
`~/.local/bin/` (see goose), then include it in `install_all`.

## 6. Register MCP services

Point the harness' own config at the shared services (see
`.agents/skills/add-mcp-service/`):

- MCP-JSON harnesses → `mcpServers.<name>.url = http://<container>:<port>/mcp`
- goose → `extensions.<name>` with `type: streamable_http`
- omp-style native config → its own keys

Nothing is shared automatically; each harness config is a separate file.

## 7. Verify

```bash
make -C <harness>              # image builds
./<harness>/<harness>-agent.sh --help
DEBUG=1 ./<harness>/<harness>-agent.sh --cmd <cli>   # prints the docker run line
# devcontainer path (needs a project with .devcontainer/devcontainer.json):
cd /some/project && /path/to/<harness>-agent.sh --help
AGENT_DEVCONTAINER=0 ./<harness>/<harness>-agent.sh --help   # bypass
make lint
```

Check: container name `<harness>-<project>-<cmd>`, workdir matches the host path,
`$HOME/.config/<dir>` persisted, MCP service reachable by container name.
