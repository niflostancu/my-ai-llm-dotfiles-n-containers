# Top-level makefile for personal AI/LLM tooling

-include config.local.mk

# Inference engine under engine/ (e.g., llama.cpp). Each engine dir has
# a Makefile (default target builds the image) and <ENGINE>.compose.yml
ENGINE ?= llama.cpp
ENGINE_COMPOSE = engine/$(ENGINE)/$(ENGINE).compose.yml
# service name inside the engine compose file (for `make tool`)
ENGINE_SERVICE ?= $(if $(filter llama.cpp,$(ENGINE)),llamacpp,$(ENGINE))
# engine GPU backend (llama.cpp: vulkan | rocm | cuda), built by
# `make docker_engine` and selected by the compose variant
GPU_PLATFORM ?= vulkan
# compose runtime knobs — overridden per machine in config.local.mk or on the CLI
LLAMA_HOST_BIND ?= 127.0.0.1
LLAMA_HOST_PORT ?= 11444
LLAMA_HOST_MODELS_DIR ?= /var/ai/llama-models
LLAMA_MODELS_PRESET ?= /etc/llamacpp/models.local.ini
SEARXNG_HOST_BIND ?=
SEARXNG_HOST_PORT ?= 11480
# what `make up` starts: all (MCP + engine) | mcp (MCP services only)
STACK ?= all

# engine dir may provide defaults/exports for its compose files (e.g. Strata)
-include engine/$(ENGINE)/engine.mk

# exported so compose interpolates them (shell env wins over any .env file)
export GPU_PLATFORM LLAMA_HOST_BIND LLAMA_HOST_PORT LLAMA_HOST_MODELS_DIR \
	LLAMA_MODELS_PRESET SEARXNG_HOST_BIND SEARXNG_HOST_PORT

.PHONY: up down tool docker_all docker_base docker_goose docker_pi docker_engine install_all

# ---- stack (single compose project) -------------------------------------
# the inference engine is added via -f only when STACK=all, so STACK=mcp
# simply skips it

compose_cmd = docker compose -f compose.yml

up:
	$(compose_cmd) $(if $(filter all,$(STACK)),-f $(ENGINE_COMPOSE)) up -d

# --remove-orphans also kills disabled containers (due to config change)
down:
	$(compose_cmd) down --remove-orphans

logs:
	$(compose_cmd) -f $(ENGINE_COMPOSE) logs -f

# one-off benchmark/tuneup script in the engine container (same image, GPU and
# mounts as the server, no ports/restart): make tool CMD="python3 /scripts/x.py"
tool:
	@test -n "$(CMD)" || { echo 'usage: make tool CMD="..."' >&2; exit 2; }
	$(compose_cmd) -f $(ENGINE_COMPOSE) run --rm $(ENGINE_SERVICE) $(CMD)

env:
	env

# ---- images -------------------------------------------------------------

docker_all: docker_base docker_goose docker_pi

docker_base:
	$(MAKE) -C base

docker_engine:
	$(MAKE) -C engine/$(ENGINE) GPU_PLATFORM=$(GPU_PLATFORM)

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
