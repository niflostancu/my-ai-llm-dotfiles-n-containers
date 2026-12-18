# Strata engine settings; included by the top-level Makefile and engine/strata/Makefile.
# Strata ships prebuilt images: ghcr.io/niko1221/strata:<version>-<flavor>
# Flavors: cuda13, cuda12, rocm-gfx110x, rocm-gfx120x, rocm-gfx1151, sycl.
# No Vulkan backend (its Vulkan support covers image generation only).

GPU_PLATFORM ?= vulkan
GPU_ROCM_GFX ?= gfx1100

STRATA_VERSION ?= 0.2.31
# cuda13: RTX 20-50, driver 580+; cuda12: Pascal/Volta or driver 575-579
STRATA_CUDA_FLAVOR ?= cuda13
# derived from GPU_ROCM_GFX (published rocm images: gfx110x, gfx120x, gfx1151)
STRATA_ROCM_FLAVOR ?= $(if $(filter gfx1100 gfx1101 gfx1102,$(GPU_ROCM_GFX)),gfx110x,$(if $(filter gfx1200 gfx1201,$(GPU_ROCM_GFX)),gfx120x,$(GPU_ROCM_GFX)))
STRATA_FLAVOR ?= $(if $(filter cuda,$(GPU_PLATFORM)),$(STRATA_CUDA_FLAVOR),$(if $(filter rocm,$(GPU_PLATFORM)),rocm-$(STRATA_ROCM_FLAVOR),$(GPU_PLATFORM)))
STRATA_IMAGE ?= ghcr.io/niko1221/strata:$(STRATA_VERSION)-$(STRATA_FLAVOR)

# runtime knobs (exported to compose); defaults mirror the LLAMA_* vars
STRATA_HOST_BIND ?= $(LLAMA_HOST_BIND)
STRATA_HOST_PORT ?= $(LLAMA_HOST_PORT)
STRATA_MODELS_DIR ?= $(LLAMA_HOST_MODELS_DIR)
# folder (or single file) of model files inside the container; empty = download
STRATA_MODEL_PATH ?=
STRATA_FAMILY ?=
STRATA_MODEL ?=
STRATA_CONTEXT ?=
STRATA_PARALLEL ?=
STRATA_VISION ?= off
STRATA_GPU ?=
STRATA_DRAFTING ?=
STRATA_TUNE ?= skip
# harnesses send "Bearer unused"; set a real key (16+ chars) before exposing on a LAN
STRATA_API_KEY ?= unused
# raw `strata launch` args, passed verbatim instead of the settings env vars above
# (space separated; values with spaces are not supported by the container wrapper)
STRATA_ARGS ?=
# AMD/Intel render group; empty falls back to the name "render" in compose
RENDER_GID ?= $(shell getent group render 2>/dev/null | cut -d: -f3)

export STRATA_IMAGE STRATA_FLAVOR STRATA_HOST_BIND STRATA_HOST_PORT \
	STRATA_MODELS_DIR STRATA_MODEL_PATH STRATA_FAMILY STRATA_MODEL \
	STRATA_CONTEXT STRATA_PARALLEL STRATA_VISION STRATA_GPU \
	STRATA_DRAFTING STRATA_TUNE STRATA_API_KEY STRATA_ARGS RENDER_GID
