# Copy as config.local.mk to customize various Makefile variables

# Set a custom docker image prefix
#IMAGE_PREFIX = yourdockername/

# llama.cpp backend: image built by `make docker_llamacpp`, also used by `make up`
# (vulkan | rocm | cuda)
#GPU_PLATFORM = cuda
# CUDA arch, only read by the cuda build (RTX 30xx=86, 40xx=89, 50xx=120)
#GPU_CUDA_ARCHITECTURES = 120

# or use autodetection:
#ifeq (,$(shell command -v nvidia-smi >/dev/null 2>&1 || echo FAIL))
#GPU_PLATFORM=cuda
#else
#GPU_PLATFORM=vulkan
#endif
#$(info Using GPU_PLATFORM=$(GPU_PLATFORM))

# What `make up` starts: all (MCP + llama.cpp) | mcp (MCP services only)
#STACK = mcp

# Pi agent configuration (pi / omp)
#PI_CFG=omp
