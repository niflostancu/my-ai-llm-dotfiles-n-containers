# Dockerfile for containerized Pi agent (various variants)

ARG BASE_IMAGE="personal/ai-ag-base"

FROM ${BASE_IMAGE}

ARG VARIANT=pi

WORKDIR /tmp

ENV PATH="/home/agent/go/bin:/home/agent/.bun/bin:$PATH" \
	PI_CODING_AGENT_DIR="${HOME}/.config/pi-agent" \
 	PI_CODING_AGENT_SESSION_DIR="${HOME}/.local/share/pi-agent/sessions"

# reuse the shared devcontainer feature layer (harness CLI + MCP addons)
COPY --chmod=755 devcontainer/harness.sh /tmp/harness.sh
COPY --from=agent-base --chmod=755 devcontainer/feature/install.sh /tmp/install-devcontainer.sh
# clean up build leftovers, but leave the read-only mcp-addons mount alone
RUN --mount=from=mcp-addons,target=/tmp/mcp-addons \
	VARIANT="${VARIANT}" AGENT_BASE_INSTALLED=1 /tmp/install-devcontainer.sh \
    && find /tmp -mindepth 1 -maxdepth 1 ! -name mcp-addons -exec rm -rf {} +
