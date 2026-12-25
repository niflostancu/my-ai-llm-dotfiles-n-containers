#!/bin/bash
# Build the bundled devcontainer runner into the user cache (one build per
# source revision). Prints the path of the resulting self-contained runner.cjs.
set -eo pipefail
DC_RUN_SRC=$(cd -- "$(dirname -- "$(realpath -e "${BASH_SOURCE[0]}")")" && pwd)

DC_CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/ai-agent/devcontainer-runner"
DC_RUN_CJS="$DC_CACHE/runner.cjs"
DC_STAMP_FILE="$DC_CACHE/.stamp"

# The devcontainers/cli TypeScript source is fetched straight from the pinned
# GitHub release tarball (curl + sha256) rather than as an npm "remote"
# dependency, so npm installs only registry packages.
DC_CLI_VERSION=0.93.0
DC_CLI_URL="https://github.com/devcontainers/cli/archive/refs/tags/v${DC_CLI_VERSION}.tar.gz"
DC_CLI_SHA256=f29e31419618acf0fc35e30381549e6d7984bb01a75cff731fdb23e0869ef514
DC_CLI_TARBALL="$DC_CACHE/vendor/devcontainers-cli-${DC_CLI_VERSION}.tar.gz"

# build stamp: recompiles runner.cjs only when the source or deps changed
_DC_STAMP=$(
	cd "$DC_RUN_SRC"
	{
		printf 'cli=%s:%s\n' "$DC_CLI_VERSION" "$DC_CLI_SHA256"
		sha256sum package.json package-lock.json build.mjs
		find src -type f -print0 | sort -z | xargs -0 sha256sum
	} | sha256sum | cut -d' ' -f1
)

if [[ -f "$DC_RUN_CJS" && -f "$DC_STAMP_FILE" && "$(cat "$DC_STAMP_FILE")" == "$_DC_STAMP" ]]; then
	printf '%s\n' "$DC_RUN_CJS"
	exit 0
fi

# dependency checks
command -v node >/dev/null || { echo "agent/devcontainer: node (>=22.12) is required" >&2; exit 1; }
command -v npm >/dev/null || { echo "agent/devcontainer: npm is required to build the runner" >&2; exit 1; }
command -v curl >/dev/null || { echo "agent/devcontainer: curl is required to fetch devcontainers/cli source" >&2; exit 1; }

mkdir -p "$DC_CACHE/vendor"
if [[ ! -f "$DC_CLI_TARBALL" || "$(sha256sum "$DC_CLI_TARBALL" | cut -d' ' -f1)" != "$DC_CLI_SHA256" ]]; then
	rm -f "$DC_CLI_TARBALL" "$DC_CLI_TARBALL.tmp"
	if ! curl -fsSL --retry 3 -o "$DC_CLI_TARBALL.tmp" "$DC_CLI_URL"; then
		rm -f "$DC_CLI_TARBALL.tmp"
		echo "agent/devcontainer: failed to download devcontainers/cli ${DC_CLI_VERSION}" >&2
		exit 1
	fi
	got=$(sha256sum "$DC_CLI_TARBALL.tmp" | cut -d' ' -f1)
	if [[ "$got" != "$DC_CLI_SHA256" ]]; then
		rm -f "$DC_CLI_TARBALL.tmp"
		echo "agent/devcontainer: devcontainers/cli tarball checksum mismatch (got $got)" >&2
		exit 1
	fi
	mv "$DC_CLI_TARBALL.tmp" "$DC_CLI_TARBALL"
fi

DC_BUILD_DIR="$DC_CACHE/build-$$"
log="$DC_CACHE/build.log"
trap 'rm -rf "$DC_BUILD_DIR"' EXIT
mkdir -p "$DC_BUILD_DIR/src"
cp "$DC_RUN_SRC/package.json" "$DC_RUN_SRC/package-lock.json" "$DC_RUN_SRC/build.mjs" "$DC_BUILD_DIR/"
cp "$DC_RUN_SRC"/src/*.ts "$DC_BUILD_DIR/src/"

if ! (cd "$DC_BUILD_DIR" && npm ci --ignore-scripts --no-audit --no-fund >"$log" 2>&1); then
	echo "agent/devcontainer: npm ci failed (log: $log)" >&2
	tail -n 20 "$log" >&2 || true
	exit 1
fi
mkdir -p "$DC_BUILD_DIR/node_modules/devcontainers-cli-src"
if ! tar -xzf "$DC_CLI_TARBALL" -C "$DC_BUILD_DIR/node_modules/devcontainers-cli-src" --strip-components=1; then
	echo "agent/devcontainer: failed to extract devcontainers/cli source" >&2
	exit 1
fi
if ! (cd "$DC_BUILD_DIR" && node build.mjs >>"$log" 2>&1); then
	echo "agent/devcontainer: build failed (log: $log)" >&2
	tail -n 20 "$log" >&2 || true
	exit 1
fi
mv "$DC_BUILD_DIR/runner.cjs" "$DC_RUN_CJS"
printf '%s\n' "$_DC_STAMP" >"$DC_STAMP_FILE"
printf '%s\n' "$DC_RUN_CJS"
