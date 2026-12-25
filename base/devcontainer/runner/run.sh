#!/bin/bash
# Launcher for the bundled devcontainer runner (used by base/agent-run.sh when
# a project's .devcontainer is active). Builds the bundle on first use.
set -eo pipefail
DC_RUN_SRC=$(cd -- "$(dirname -- "$(realpath -e "${BASH_SOURCE[0]}")")" && pwd)

# dependency checks
command -v node >/dev/null || { echo "agent/devcontainer: node (>=22.12) is required" >&2; exit 1; }
node -e 'const [a, b] = process.versions.node.split(".").map(Number); process.exit(a > 22 || (a === 22 && b >= 12) ? 0 : 1)' \
	|| { echo "agent/devcontainer: node >= 22.12 required (found $(node -v))" >&2; exit 1; }

# first invoke the builder, which prints the name of the cached runner.cjs
runner=$("$DC_RUN_SRC/build.sh")
exec node "$runner" "$@"

