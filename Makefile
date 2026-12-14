# Top-level makefile for personal AI/LLM tooling

-include config.local.mk

# llama.cpp backend: built by `make docker_llamacpp` and used by `make up`
# (vulkan | rocm | cuda)
GPU_PLATFORM ?= vulkan
# compose runtime knobs — overridden per machine in config.local.mk or on the CLI
LLAMA_HOST_BIND ?= 127.0.0.1
LLAMA_HOST_PORT ?= 11444
LLAMA_HOST_MODELS_DIR ?= /var/ai/llama-models
LLAMA_MODELS_PRESET ?= /etc/llamacpp/models.local.ini
SEARXNG_HOST_BIND ?=
SEARXNG_HOST_PORT ?= 11480
# what `make up` starts: all (MCP + llama.cpp) | mcp (MCP services only)
STACK ?= all

# exported so compose interpolates them (shell env wins over any .env file)
export GPU_PLATFORM LLAMA_HOST_BIND LLAMA_HOST_PORT LLAMA_HOST_MODELS_DIR \
	LLAMA_MODELS_PRESET SEARXNG_HOST_BIND SEARXNG_HOST_PORT

.PHONY: up down docker_all docker_base docker_goose docker_pi docker_llamacpp install_all

# ---- stack (single compose project) -------------------------------------
# llama.cpp is behind the `llamacpp` profile, so STACK=mcp simply skips it

compose_cmd = docker compose -f compose.yml

up:
	$(compose_cmd) $(if $(filter all,$(STACK)),--profile llamacpp) up -d

down:
	$(compose_cmd) --profile llamacpp down

logs:
	$(compose_cmd) logs -f

env:
	env

# ---- images -------------------------------------------------------------

docker_all: docker_base docker_goose docker_pi

docker_base:
	$(MAKE) -C base

docker_llamacpp:
	$(MAKE) -C engine/llama.cpp GPU_PLATFORM=$(GPU_PLATFORM)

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
