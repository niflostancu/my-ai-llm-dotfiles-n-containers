# Copy as config.local.mk to customize various Makefile variables

# Set a custom docker image prefix
#IMAGE_PREFIX = yourdockername/

# Inference engine under engine/ (dir with a Makefile + <name>.compose.yml)
#ENGINE = llama.cpp
# Engine GPU backend: image built by `make docker_engine`, used by `make up`
# (vulkan | rocm | cuda)
#GPU_PLATFORM = cuda
# CUDA arch, only read by the cuda build (RTX 30xx=86, 40xx=89, 50xx=120)
#GPU_CUDA_ARCHITECTURES = 120

# Compose runtime env, exported to `docker compose` by `make up` / `make down`
LLAMA_HOST_BIND = 127.0.0.1
LLAMA_HOST_PORT = 11444
# host path bind-mounted read-only at /models inside the llama server
LLAMA_HOST_MODELS_DIR = /var/ai/llama-models
LLAMA_MODELS_PRESET = /etc/llamacpp/models.local.ini
# SEARXNG_HOST_BIND = 127.0.0.1
# SEARXNG_HOST_PORT = 11480

# What `make up` starts: all (MCP + llama.cpp) | mcp (MCP services only)
#STACK = mcp

# Pi agent configuration (pi / omp)
#PI_CFG=omp
