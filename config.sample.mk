# Copy as config.local.mk to customize various Makefile variables

# Set a custom docker image prefix
#IMAGE_PREFIX = yourdockername/

# Inference engine under engine/ (dir with a Makefile + <name>.compose.yml)
#ENGINE = llama.cpp
# Engine GPU backend: image built/pulled by `make docker_engine`, used by `make up`
# (llama.cpp: vulkan | rocm | cuda; strata: cuda | rocm | sycl, no vulkan)
#GPU_PLATFORM = cuda
# CUDA arch, only read by the llama.cpp cuda build (RTX 30xx=86, 40xx=89, 50xx=120)
#GPU_CUDA_ARCHITECTURES = 120
# ROCm target arch (llama.cpp image name; strata picks gfx110x/gfx120x/gfx1151)
#GPU_ROCM_GFX = gfx1100

# Compose runtime env, exported to `docker compose` by `make up` / `make down`
LLAMA_HOST_BIND = 127.0.0.1
LLAMA_HOST_PORT = 11444
# host path bind-mounted read-only at /models inside the llama server
LLAMA_HOST_MODELS_DIR = /var/ai/llama-models
LLAMA_MODELS_PRESET = /etc/llamacpp/models.local.ini

# Strata engine (ENGINE=strata): prebuilt ghcr.io images, no local build
#STRATA_VERSION = 0.2.31
#STRATA_CUDA_FLAVOR = cuda13      # cuda13 (RTX 20-50, driver 580+) | cuda12 (Pascal/Volta)
# runtime knobs default to the LLAMA_* ones above when unset
#STRATA_HOST_BIND = 127.0.0.1
#STRATA_HOST_PORT = 11444
#STRATA_MODELS_DIR = /var/ai/llama-models   # mounted read-only at /models
#STRATA_MODEL_PATH = /models/<model>        # existing .gguf/.strata file or folder; empty = download
#STRATA_FAMILY = qwen
#STRATA_MODEL = IQ3_XXS
#STRATA_CONTEXT = 32k
#STRATA_PARALLEL =
#STRATA_VISION = off
#STRATA_GPU =
#STRATA_DRAFTING = auto
#STRATA_TUNE = skip
#STRATA_API_KEY = unused          # harnesses send Bearer "unused"; use a real 16+ char key on a LAN
# SEARXNG_HOST_BIND = 127.0.0.1
# SEARXNG_HOST_PORT = 11480

# What `make up` starts: all (MCP + llama.cpp) | mcp (MCP services only)
#STACK = mcp

# Pi agent configuration (pi / omp)
#PI_CFG=omp
