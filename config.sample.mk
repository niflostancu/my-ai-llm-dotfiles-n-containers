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
# llama.cpp flags:
LLAMA_HOST_BIND = 127.0.0.1
LLAMA_HOST_PORT = 11444
# host path bind-mounted read-only at /models inside the llama server
LLAMA_HOST_MODELS_DIR = /var/ai/llama-models
LLAMA_MODELS_PRESET = /etc/llamacpp/models.local.ini

# SSH-forward pseudo-engine (ENGINE=ssh-forward): forwards a llama.cpp server
# on a remote host to the local port via `ssh -N -L` (host network, base image).
#SSH_FORWARD_TARGET = my-llm-server

# Strata engine (ENGINE=strata): check out engine/strata/engine.mk
#STRATA_MODELS_DIR = /var/ai/llama-models   # mounted read-only at /models
#STRATA_MODEL_PATH = /models/<model>        # existing .gguf/.strata file or folder; empty = download
#STRATA_FAMILY = ...
# raw `strata launch` args appended in the container; when set, the settings env vars above are not translated
#STRATA_ARGS = --model-path /models/<model> --family qwen4-35b-a3b --context 32k

# SEARXNG_HOST_BIND = 127.0.0.1
# SEARXNG_HOST_PORT = 11480

# What `make up` starts: all (MCP + llama.cpp) | mcp (MCP services only)
#STACK = mcp

# Pi agent configuration (pi / omp)
#PI_CFG=omp
