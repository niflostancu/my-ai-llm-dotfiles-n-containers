# Strata makefile: prebuilt images from ghcr.io, nothing is built locally.

-include ../../config.local.mk
include engine.mk

.PHONY: all pull
all: pull
pull:
	@case "$(STRATA_FLAVOR)" in \
		cuda13|cuda12|sycl|rocm-gfx110x|rocm-gfx120x|rocm-gfx1151) ;; \
		*) echo "strata: no prebuilt image for GPU_PLATFORM=$(GPU_PLATFORM) (flavor '$(STRATA_FLAVOR)'); use cuda, rocm or sycl" >&2; exit 1 ;; \
	esac
	docker pull $(STRATA_IMAGE)

