---
name: add-container-addon
description: Add an in-image tool or CLI addon (code indexer, web fetcher, formatter) to this stack so it is present inside agent images and devcontainer builds. Use when adding a binary/tool under mcp-servers/ or when an agent needs a CLI that isn't in the base image.
---

# Add a container addon

An **addon** is a tool installed into the agent image at build time. It lives in
`mcp-servers/<name>/install.sh`. Presence of `install.sh` is the registration
mechanism — nothing else lists addons.

Two build paths must both work:

1. **image build** (`<harness>/Dockerfile`) — `--build-context mcp-addons=../mcp-servers/`
   then the shared feature installer loops over `mcp-addons/*/install.sh`
   (pi and goose both do this — see step 4).
2. **devcontainer build** (`base/devcontainer/run.sh`) — copies every
   `mcp-servers/*/` that has `install.sh` into the staged feature and runs them.

## 1. Create `mcp-servers/<name>/install.sh`

Reference: `mcp-servers/code-indexing/install.sh` (static binary) and
`mcp-servers/ketch/install.disable.sh` (Go tool + user config).

```bash
#!/bin/bash
# Installs <tool> (run as root)
set -eo pipefail

# pin a version; resolve arch explicitly
case "$(uname -m)" in
  x86_64)  arch=x86_64 ;;
  aarch64 | arm64) arch=arm64 ;;
  *) echo "unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac

version=v1.2.3
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL -o "$tmp/<tool>.tar.gz" \
	"https://github.com/<owner>/<repo>/releases/download/${version}/<tool>_${version}_linux_${arch}.tar.gz"
tar -xzf "$tmp/<tool>.tar.gz" -C "$tmp"

install -m 0755 "$tmp/<tool>" /usr/local/bin/<tool>
echo "installed <tool> ${version} to /usr/local/bin/<tool>"
```

Rules:
- Runs as **root** at build time → install to `/usr/local/bin` (or `/usr/local`).
- For a user-level install, drop privileges explicitly:
  `gosu "${AGENT_USER:-agent}" ...` (ketch does; `AGENT_USER` may be unset at
  build time, hence the default). User-level config goes under
  `/home/agent/.config/<name>/` — the runtime entrypoint chowns `/home/agent`.
- Use `mktemp -d` + `trap` cleanup; never leave downloads in the layer.
- Check the arch; fail loudly instead of installing a wrong-arch binary.
- **Prefer static binaries.** If the tool needs a runtime library or package,
  add it to `MINIMAL_PACKAGES` in `base/scripts/install-base.sh` so the base
  image and devcontainer builds get it too (devcontainer path uses the
  `minimal` profile, and `AGENT_BASE_INSTALLED=1` skips it entirely).
- Idempotent-ish: `command -v <tool> >/dev/null && exit 0` is fine, but the
  feature may be re-run in a fresh layer anyway.
- Pin versions and bump deliberately; no `@latest` except where it's the existing
  convention (cymbal resolves the latest release tag via the GitHub API).
- Disabled addon? Suffix the script `install.disable.sh` (ketch) so the glob
  skips it. Don't delete it.

## 2. Ship default config (optional)

```
mcp-servers/<name>/
├── install.sh
└── config/          # copied to /home/agent/.config/<name>/
```

In `install.sh`:

```bash
rsync -avh --mkpath ./config/ /home/agent/.config/<name>/
chown -R agent:ai-agents /home/agent/.config/<name>
```

Keep config minimal and non-secret; secrets belong in the compose `.env` or the
harness env-file, not in the image.

## 3. Wire it into compose, only if it is a service

If the tool also exposes a network MCP endpoint, it is a **service**: keep the
compose file separate in the same directory and follow
`.agents/skills/add-mcp-service/`. Both can coexist (CLI + service).

## 4. Check each image path

- `pi/Dockerfile` and `goose/Dockerfile`: both mount all of `mcp-servers/` and
  run the shared feature installer — a new addon is picked up automatically, no
  Dockerfile change.
- Only a Dockerfile that does **not** use the feature (or a variant that skips
  addons) needs its own `RUN --mount=from=mcp-addons ... ./install.sh`.
  Don't mask its failure with `|| true`.
- devcontainer feature (`base/devcontainer/feature/install.sh`): loops over all
  `mcp-addons/*/install.sh` — nothing to do.

## 5. Verify

```bash
make docker_pi                    # or docker_goose
docker run --rm personal/ai-ag-pi command -v <tool>
docker run --rm personal/ai-ag-pi <tool> --version

# devcontainer path: in a project with .devcontainer/devcontainer.json
cd ~/some/project && /home/niflo/Documents/Personal/Containers/ai/pi/pi-agent.sh \
	--cmd bash -c 'command -v <tool> && <tool> --version'
make lint
```

If the tool must be found by the `agent` user, confirm the install location is
in the image PATH (`/usr/local/bin` is; `/root/...` is not). If you add a new
PATH entry, update both `base/devcontainer/feature/devcontainer-feature.json`
(`containerEnv.PATH`) and the harness Dockerfile `ENV` only if it's
harness-specific.
