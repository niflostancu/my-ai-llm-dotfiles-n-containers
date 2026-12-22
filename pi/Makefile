# Customized Pi Coding Agent makefile

# set to either pi/omp (recommended: inside config.local.mk)
PI_CFG ?= pi

XDG_DATA_HOME ?= $(HOME)/.local/share

IMAGE_PREFIX = personal/
docker_pi_args = \
	--build-arg "BASE_IMAGE=$(IMAGE_PREFIX)ai-ag-base" \
	--build-context mcp-addons=../mcp-servers/ \
	--build-context agent-base=../base/

docker_pi-image-name = ai-ag-pi
docker_pi-dockerfile = Dockerfile
docker_pi-buildx-args = $(docker_pi_args) --build-arg VARIANT=pi

docker_omp-image-name = ai-ag-pi-omp
docker_omp-dockerfile = Dockerfile
docker_omp-buildx-args = $(docker_pi_args)  --build-arg VARIANT=omp

-include ../config.local.mk
include ../base/_docker_lib.mk

.PHONY: all build install
all: build
build: docker_$(PI_CFG)_build

$(call add_docker_target,docker_pi)
$(call add_docker_target,docker_omp)

install:
	PI_SUFFIX=""; [ "$(PI_CFG)" = "pi" ] || PI_SUFFIX="-$(PI_CFG)"; \
		rsync -avh --exclude="node_modules/" --exclude="settings.tpl.jsonc" \
			--exclude="settings.json" \
			"./config-$(PI_CFG)/" "$(HOME)/.config/pi-agent$$PI_SUFFIX/"; \
	RUNTIME="$(HOME)/.config/pi-agent$$PI_SUFFIX/settings.json"; \
	TEMPLATE="./config-$(PI_CFG)/settings.tpl.jsonc"; \
	if [ -f "$$RUNTIME" ]; then \
		sed '/^[[:space:]]*\/\//d' "$$TEMPLATE" | jq -s '.[0] * .[1]' "$$RUNTIME" - > "$$RUNTIME.tmp" && mv "$$RUNTIME.tmp" "$$RUNTIME"; \
	else \
		sed '/^[[:space:]]*\/\//d' | jq '.' > "$$RUNTIME"; \
	fi; \
	echo "PI_CFG=$(PI_CFG)" > "$(HOME)/.config/pi-agent-default.env"
	ln -sf "$(abspath pi-agent.sh)" "$(HOME)/.local/bin/pi-agent.sh"

