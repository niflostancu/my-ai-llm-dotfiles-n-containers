#!/bin/bash
# Tests for the devcontainer runner (base/devcontainer/runner):
#   - dry-run config/overlay/mount/exec generation for compose + image projects
#   - naming scheme (bash helpers + runner)
#   - wrapper integration (pi-agent.sh) against a stubbed docker CLI
# No docker daemon is needed; the stub logs every invocation and fakes enough
# of docker/compose for devcontainers/cli's launch() to complete.
# shellcheck disable=SC2034 # globals used by the sourced test fragments
set -eo pipefail

here=$(cd -- "$(dirname -- "$(realpath -e "${BASH_SOURCE[0]}")")" && pwd)
root=$(cd -- "$here/../../.." && pwd)
fixtures="$here/fixtures"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export XDG_CACHE_HOME="$tmp/cache"

runner=$("$root/base/devcontainer/runner/build.sh")

# shellcheck source=lib.sh
source "$here/lib.sh"
# shellcheck source=test-dry-run.sh
source "$here/test-dry-run.sh"
# shellcheck source=test-naming.sh
source "$here/test-naming.sh"
# shellcheck source=test-integration.sh
source "$here/test-integration.sh"

echo "ok: devcontainer runner tests passed"
