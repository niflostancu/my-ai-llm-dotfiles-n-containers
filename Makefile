# Top-level makefile for personal AI/LLM tooling

-include config.local.mk

# llama.cpp backend: built by `make docker_llamacpp` and used by `make up`
# (vulkan | rocm | cuda)
GPU_PLATFORM ?= vulkan
# what `make up` starts: all (MCP + llama.cpp) | mcp (MCP services only)
STACK ?= all

# docker compose reads GPU_PLATFORM from the environment for its include line
export GPU_PLATFORM

.PHONY: up down docker_all docker_base docker_goose docker_pi docker_llamacpp install_all

# ---- stack (single compose project) -------------------------------------
# llama.cpp is behind the `llamacpp` profile, so STACK=mcp simply skips it

compose_cmd = docker compose -f compose.yml \
	$(if $(wildcard llama.cpp/.env),--env-file llama.cpp/.env)

up:
	$(compose_cmd) $(if $(filter all,$(STACK)),--profile llamacpp) up -d

down:
	$(compose_cmd) --profile llamacpp down

# ---- images -------------------------------------------------------------

docker_all: docker_base docker_goose docker_pi

docker_base:
	$(MAKE) -C base

docker_llamacpp:
	$(MAKE) -C llama.cpp GPU_PLATFORM=$(GPU_PLATFORM)

docker_goose:
	$(MAKE) -C goose

docker_pi:
	$(MAKE) -C pi

install_all:
	$(MAKE) -C goose install
	$(MAKE) -C pi install

# ---- lint --------------------------------------------------------------
# see scripts/lint.sh (needs shellcheck, jq, python3-yaml)

.PHONY: lint lint-sh lint-config
lint:
	@./scripts/lint.sh
lint-sh:
	@./scripts/lint.sh sh
lint-config:
	@./scripts/lint.sh config
