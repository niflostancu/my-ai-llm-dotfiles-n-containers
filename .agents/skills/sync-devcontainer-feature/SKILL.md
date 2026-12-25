---
name: sync-devcontainer-feature
description: Change or extend the shared devcontainer feature (base/devcontainer, base/scripts, harness installers) so project .devcontainer builds and the harness images stay consistent. Use when editing base/devcontainer/run.sh, feature/install.sh, feature/devcontainer-feature.json, the entrypoint/UID scripts, or adding a harness that must work in project devcontainers.
---

# Keep the devcontainer feature in sync

One code path builds project devcontainers and harness images. If you change it
in one place, the other must still work.

## Data flow

`pi-agent.sh` / `goose-agent.sh` → `agent_run` → `agent_setup()` →
`dc_agent_setup <harness> "$agent_image" [variant]` in
`base/devcontainer/run.sh`:

1. If `${WORKDIR}/.devcontainer/devcontainer.json` (or `${WORKDIR}/.devcontainer.json`)
   is missing, or `AGENT_DEVCONTAINER=0` (legacy `PI_DEVCONTAINER`), do nothing
   → stock image via `docker run`.
2. Otherwise `dc_agent_setup` sets `AGENT_DEVCONTAINER_ACTIVE` +
   `AGENT_DEVCONTAINER_HARNESS`/`_VARIANT` and resolves `remoteUser` →
   `DOCKER_USERNAME` (so wrappers can build container-side paths).
3. `agent_run` (after `agent_setup`) exports the wrapper config as
   `DC_AGENT_*` env (arrays as JSON via `jq`) and `exec`s
   `base/devcontainer/runner/run.sh "$@"` — the runner parses the **same**
   flags/env as the non-dev path.
4. `runner/run.sh` → `build.sh` builds `runner.cjs` into
   `${XDG_CACHE_HOME:-$HOME/.cache}/ai-agent/devcontainer-runner/` (once per
   source stamp). It downloads the pinned `devcontainers/cli` release tarball
   with `curl` (sha256-verified), runs `npm ci` (registry packages only:
   esbuild + upstream runtime deps), extracts the source into the build dir,
   and bundles with esbuild; then runs `node runner.cjs`.
5. `runner/src/main.ts`:
   - assembles the Feature dir in `.../features/<harness>-<hash>/` (`feature/*`,
     `scripts/`, `harness.sh`, `mcp-addons/<name>/` for every `mcp-servers/*/`
     with an `install.sh`) — content-hashed, no project copy;
   - writes an overlay `devcontainer.json` into
     `.../projects/<harness>-<NAME>-<hash>/` (absolute real compose/workspace
     paths, `containerUser: root`, `containerEnv` AGENT_UID/GID/USER/SUDO/HOME,
     `runArgs` network/add-host/memory/cpus/init for single-container,
     `workspaceFolder=WORKDIR` + `workspaceMount` for single, a generated
     `agent-compose.yml` with `extra_hosts`/`mem_limit`/`cpus`/`init` appended
     to `dockerComposeFile` for compose);
   - writes a shell-quoted `agent-entrypoint.env` (agent_env + `--env-file`)
     mounted into the container so secrets never appear in `docker exec` argv;
   - calls the bundled devcontainers/cli programmatic
     `launch({ workspaceFolder, overrideConfigFile, additionalFeatures: {<featureDir>: {variant}}, additionalMounts, ... })`:
     upstream builds/extends the image (single or compose services) and starts
     the containers, applying the feature `entrypoint`, mounts, env and labels;
   - for compose: `docker network connect ai-agents-net <containerId>`;
   - runs the agent via `docker exec -i [-t] -u root -w "$WORKDIR" … <id>
     /bin/sh -c '. /tmp/agent-entrypoint.env; exec /usr/local/bin/agent-entrypoint.sh "$@"' sh <cmd…>`
     so `ct-set-agent-uid.sh` maps UID/GID + sudoers, then `gosu` to
     `AGENT_USER`;
   - cleans up (single: `docker rm -f`; compose: rm containers/networks by
     project label) unless `AGENT_DEVCONTAINER_KEEP=1`.

Inside the build, `feature/install.sh` runs as root from the feature dir
and in this order:

1. **base layer** — only when `AGENT_BASE_INSTALLED` is empty (the devcontainer
   path): `scripts/install-base.sh minimal`, copy `ct-set-agent-uid.sh` +
   `entrypoint-base.sh` to `/usr/local/bin/`, symlink `agent-entrypoint.sh`.
   Harness Dockerfiles pass `AGENT_BASE_INSTALLED=1` and skip this.
2. **harness** — `. ./harness.sh && install_harness`.
3. **addons** — `(cd mcp-addons/<name> && ./install.sh)` for each.

## The contract (checklist when editing)

- `feature/install.sh` must keep working **twice**: with and without
  `AGENT_BASE_INSTALLED`. Any new build dependency has to exist in the base
  image (`install-base.sh full`) *and* in the devcontainer path
  (`install-base.sh minimal`, or installed by the feature itself).
- Any `base/scripts/*` file needed at **runtime** must be copied to
  `/usr/local/bin/` in `feature/install.sh`. Currently only
  `ct-set-agent-uid.sh` and `entrypoint-base.sh` are; the rest are build-time.
- `feature/devcontainer-feature.json`:
  - `entrypoint` must be `/usr/local/bin/agent-entrypoint.sh`; the devcontainer
    CLI applies feature entrypoints automatically (single and compose) and the
    runner also invokes it explicitly for `docker exec` (as root).
  - `containerEnv.HOME` / `PATH` are applied to every devcontainer build; keep
    them additive and consistent with the harness Dockerfile `ENV` (don't drop
    `/usr/local/bin`, `~/.bun/bin`, `~/go/bin`). The runner's overlay sets
    `HOME=/home/<DOCKER_USERNAME>` so a project `remoteUser` gets the right home.
  - New options need a matching read in `install.sh`
    (`${OPTION_NAME:-default}`); devcontainer passes them uppercased.
- `install_harness()` (in `<harness>/devcontainer/harness.sh`):
  - installs into `/usr/local/bin`, pinned version, arch switch, clear failure;
  - must not assume user config or a TTY;
  - single-variant harnesses receive `VARIANT=<harness>` — ignore it (goose);
  - pin the version here and nowhere else: both the harness image and the
    devcontainer build call this function (goose keeps `GOOSE_VERSION` here).
- Addons: the feature installs **all** `mcp-servers/*/install.sh`, and both
  harness Dockerfiles go through the feature — nothing to add per image.
- `dc_expand` (in `base/devcontainer/run.sh`) is now used only for
  `remoteUser` → `DOCKER_USERNAME`; it supports `localEnv`/`env` (with
  `:default`), `containerEnv`, `localWorkspaceFolder[Basename]`,
  `containerWorkspaceFolder[Basename]`, `containerUserHomeFolder` (hardcoded
  `/home/agent`). Unknown vars expand to empty — extend it only if a project's
  `remoteUser` needs it. All other devcontainer variables/JSONC are handled by
  the runner via upstream devcontainers/cli.
- `remoteUser` becomes `AGENT_USER` (fallback `agent`); the container is always
  started as root (`containerUser: root` in the runner overlay) so
  `ct-set-agent-uid.sh` can adjust UID/GID + sudoers, then `gosu` drops
  privileges.
- The runner does not use the `devcontainer`/`npx` CLI or npm remote deps: it
  fetches the pinned `devcontainers/cli` source tarball with `curl` + sha256
  (`DC_CLI_VERSION`/`DC_CLI_SHA256` in `runner/build.sh`). Host requirements:
  `jq` for the wrapper env export, `node >= 22.12`, plus `curl` and `npm`
  (registry only) on first use (builds into the cache; see `.../build.log` on
  failure).
- Runner source patches (`base/devcontainer/runner/build.mjs`): local Features
  are allowed to be an absolute path (our cache feature dir), and the built
  image uses `<image-prefix>/ai-ag-<wrapper>-<name>` (from
  `DC_AGENT_IMAGE_NAME`, passed by the runner; compose projects set it via
  `image:` in `agent-compose.yml`). Compose projects get their shared prefix
  from the top-level `name: ai-ag-<wrapper>-<name>` in `agent-compose.yml`
  (no hardcoded container/volume/network names). If an upstream bump changes
  `containerFeaturesConfiguration.ts`, `utils.ts` or `containerFeatures.ts`,
  the build fails loudly until the patches are updated.

## Test matrix (run after any feature change)

```bash
# 1. stock image path still works
./pi/pi-agent.sh --help

# 2. devcontainer runner tests (dry-run config + stubbed docker full flow)
./base/devcontainer/tests/test-runner.sh

# 3. devcontainer path on a real project (compose or Dockerfile)
./pi/pi-agent.sh --cmd bash -c 'command -v pi && id'
# dry-run the overlay/mounts/exec without touching docker:
DC_AGENT_DRY_RUN=1 ./pi/pi-agent.sh --name t --cmd true   # (internal; see tests)

# 4. opt-out and legacy flag
AGENT_DEVCONTAINER=0 ./pi/pi-agent.sh --help
PI_DEVCONTAINER=0 ./pi/pi-agent.sh --help

# 5. images and linters
make docker_all
make lint
```

Also verify a project whose `.devcontainer` uses `containerEnv`/`localEnv`,
a compose project with sibling services, and one with no `.devcontainer`.

## Gotchas

- The feature dir is content-hashed and rebuilt on any change under
  `base/devcontainer/feature`, `base/scripts`, `<harness>/devcontainer/harness.sh`
  or `mcp-servers/*/install.sh`; stale caches are not an issue.
- Feature changes invalidate the Docker layer cache from the feature COPY
  onward, including addon installs.
- Container starts as root, final agent process is `gosu`'d to `AGENT_USER`
  from `docker exec -u root`; don't remove `containerUser: root` in the overlay.
- Compose projects: `agent-compose.yml` only adds `extra_hosts`/limits/init;
  `ai-agents-net` is attached after `up` via `docker network connect`, so the
  container keeps the project's default network for inter-service traffic.
- `postCreateCommand` etc. are skipped by default (like the old devcontainer
  path); set `AGENT_DEVCONTAINER_POST_CREATE=1` to run upstream lifecycle hooks.
- Env-file/agent_env secrets are written to `agent-entrypoint.env` (0600) in
  the project cache dir and bind-mounted at `/tmp/agent-entrypoint.env`, not
  passed on the `docker exec` command line.
- If `install.sh` fails mid-way, the error is buried in buildx output — check
  `DEBUG=1` and grep `[agent feature]`; runner build failures log to
  `${XDG_CACHE_HOME:-$HOME/.cache}/ai-agent/devcontainer-runner/build.log`.
