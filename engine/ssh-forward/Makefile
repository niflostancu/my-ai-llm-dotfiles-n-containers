# SSH-forward pseudo-engine: no image to build or pull; the service runs
# `ssh -N -L` on personal/ai-ag-base. `make docker_engine` only checks the
# configuration, so a missing target fails here instead of in a restart loop.

-include ../../config.local.mk
include engine.mk

.PHONY: all check
all: check
check:
	@test -n "$(SSH_FORWARD_TARGET)" || { \
		echo "ssh-forward: SSH_FORWARD_TARGET is empty; set it in config.local.mk (e.g. SSH_FORWARD_TARGET = my-llm-server)" >&2; \
		exit 2; }
	@echo "ssh-forward: forwarding $(SSH_FORWARD_LOCAL_BIND):$(SSH_FORWARD_LOCAL_PORT) -> $(SSH_FORWARD_REMOTE_HOST):$(SSH_FORWARD_REMOTE_PORT) via $(SSH_FORWARD_TARGET) (image: personal/ai-ag-base, run 'make docker_base' first)"
