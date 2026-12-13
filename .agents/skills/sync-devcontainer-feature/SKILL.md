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

1. If `${WORKDIR}/.devcontainer/devcontainer.json` is missing, or
   `AGENT_DEVCONTAINER=0` (legacy `PI_DEVCONTAINER`), do nothing → stock image.
2. Stage into `${XDG_CACHE_HOME:-$HOME/.cache}/ai-agent/<harness>-<dirname>-<sha10>/`:
   - `rsync -a "$workdir/"` (the **whole** project; the devcontainer build may
     COPY from it),
   - `.devcontainer/agent/` ← `base/devcontainer/feature/*`,
   - `.devcontainer/agent/scripts/` ← `base/scripts/*`,
   - `.devcontainer/agent/harness.sh` ← `<harness>/devcontainer/harness.sh`,
   - `.devcontainer/agent/mcp-addons/<name>/` ← every `mcp-servers/*/` with an
     `install.sh`,
   - `.devcontainer/agent/BASE_IMAGE_ID` ← the base image's docker ID (from
     `.image`) or a hash of `.build.dockerfile`, so a rebuilt base invalidates
     the layer cache (BuildKit won't re-resolve a moved tag).
3. Rewrite `.devcontainer/devcontainer.json`, merging
   `.features["./agent"] = {variant: <variant>}` (variant defaults to the
   harness name; pi passes `PI_CFG`).
4. `devcontainer build --workspace-folder <stage> --image-name <prefix>/ai-ag-<harness>-<NAME>`.
5. Point the run at that image, force `--entrypoint /usr/local/bin/agent-entrypoint.sh
   --user root`, forward the image's original entrypoint in
   `AGENT_ORIG_ENTRYPOINT`, append the project's `runArgs`/`mounts`, and map
   `remoteUser` → `AGENT_USER`.

Inside the build, `feature/install.sh` runs as root from the staged feature dir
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
  - `entrypoint` must be `/usr/local/bin/agent-entrypoint.sh` (devcontainer
    images only record it in the `devcontainer.metadata` label, which is why
    `dc_agent_setup` passes `--entrypoint` explicitly — don't remove either).
  - `containerEnv.HOME` / `PATH` are applied to every devcontainer build; keep
    them additive and consistent with the harness Dockerfile `ENV` (don't drop
    `/usr/local/bin`, `~/.bun/bin`, `~/go/bin`).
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
- `dc_expand` supports only a subset of devcontainer variables: `localEnv`/`env`
  (with `:default`), `containerEnv`, `localWorkspaceFolder[Basename]`,
  `containerWorkspaceFolder[Basename]`, `containerUserHomeFolder` (hardcoded
  `/home/agent`). Unknown vars (e.g. `${secret:...}`) expand to empty — extend
  `dc_expand` + its comment if a project needs more.
- JSONC handling is `sed '/^[[:space:]]*\/\//d'` — full-line `//` comments only.
  Keep that assumption in both `dc_build_image` and `dc_run_args`.
- Mounts support `source=,target=,type=bind|volume` in any order; `~` maps to
  host `$HOME` (source) and `/home/agent` (target); relative sources are
  resolved against `$WORKDIR`. New syntax (e.g. `consistency=`) needs code.
- `remoteUser` becomes `AGENT_USER`; the entrypoint gosu's to it and falls back
  to `agent` if the user doesn't exist in the image. `AGENT_UID/GID` fixups in
  `ct-set-agent-uid.sh` always run first (that's why the container starts as
  root: `--user root` in `dc_agent_setup`).
- Host requirements: `jq`, `rsync`, `sha256sum`, and either `devcontainer` or
  `npx` (`dc_cli` prefers the CLI).

## Test matrix (run after any feature change)

```bash
# 1. stock image path still works
./pi/pi-agent.sh --help

# 2. devcontainer path — minimal project
mkdir -p /tmp/dc-test/.devcontainer
cat > /tmp/dc-test/.devcontainer/devcontainer.json <<'JSON'
{
  // a full-line comment is legal here
  "image": "debian:13",
  "remoteUser": "vscode",
  "runArgs": ["--cap-add=SYS_PTRACE"],
  "mounts": ["source=~/.cache/dc-test,target=/cache,type=bind"]
}
JSON
cd /tmp/dc-test && /home/niflo/Documents/Personal/Containers/ai/pi/pi-agent.sh --help

# 3. inspect the staged context + image
ls -a ~/.cache/ai-agent/
docker image inspect personal/ai-ag-pi-dc-test --format '{{json .Config.Entrypoint}}'
docker run --rm personal/ai-ag-pi-dc-test id          # AGENT_UID mapped user
docker run --rm --entrypoint /bin/bash personal/ai-ag-pi-dc-test -lc 'command -v pi'

# 4. opt-out and legacy flag
AGENT_DEVCONTAINER=0 ./pi/pi-agent.sh --help
PI_DEVCONTAINER=0 ./pi/pi-agent.sh --help

# 5. images and linters
make docker_all
make lint
```

Also verify a project whose `.devcontainer` uses `containerEnv`/`localEnv` in
`runArgs`, and one with no `.devcontainer` at all.

## Gotchas

- Staged dir name includes a hash of the absolute project path; two checkouts of
  the same project build separately.
- The stage is a full rsync of the project — huge `node_modules`/build dirs make
  every build slow. The devcontainer CLI honors `.dockerignore`, so exclude
  there rather than changing the rsync.
- Docker layer cache makes rebuilds cheap; a changed feature file invalidates
  from that COPY onward, including the addon installs.
- `--user root` is required (UID fixups) but the final process is `gosu`'d back
  to `AGENT_USER`; don't "fix" it to `--user agent`.
- The image tag is derived from the project directory name (`basename`), not the
  compose project — long names still work but tags are lowercase-sensitive in
  some Docker versions; keep test dirs lowercase.
- Devcontainer images don't inherit the base image ENTRYPOINT metadata, so
  `agent-entrypoint.sh` must exist as a real file **and** be passed explicitly;
  both halves are load-bearing.
- If `install.sh` fails mid-way, the error is buried in buildx output — rerun
  with `V=1` (plain progress) or `DEBUG=1` and grep `[agent feature]`.
