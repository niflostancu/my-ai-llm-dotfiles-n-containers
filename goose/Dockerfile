# Dockerfile for containerized AAIF Goose agent
# The official prebuilt CLI is installed by the shared devcontainer feature
# (see devcontainer/harness.sh), the same way the devcontainer path does it.

ARG BASE_IMAGE="personal/ai-ag-base"

FROM ${BASE_IMAGE}

WORKDIR /tmp

# reuse the shared devcontainer feature layer (harness CLI + MCP addons)
COPY --chmod=755 devcontainer/harness.sh /tmp/harness.sh
COPY --from=agent-base --chmod=755 devcontainer/feature/install.sh /tmp/install-devcontainer.sh
# clean up build leftovers, but leave the read-only mcp-addons mount alone
RUN --mount=from=mcp-addons,target=/tmp/mcp-addons \
	VARIANT=goose AGENT_BASE_INSTALLED=1 /tmp/install-devcontainer.sh \
	&& find /tmp -mindepth 1 -maxdepth 1 ! -name mcp-addons -exec rm -rf {} +
