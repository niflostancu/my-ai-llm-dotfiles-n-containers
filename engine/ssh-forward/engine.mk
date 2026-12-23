# SSH-forward pseudo-engine settings; included by the top-level Makefile and
# engine/ssh-forward/Makefile.
# Image command runs `ssh -N -L LOCAL_BIND:REMOTE_HOST ...` on ai-ag-base (with 
# openssh-client installed) with network_mode: host;
# Key material comes from the host's ~/.ssh, mounted read-only at
# /home/agent/.ssh; authentication is key-only (BatchMode), so set up a key
# (and ~/.ssh/config entry) for the target first.

SSH_FORWARD_TARGET ?= # ssh destination, e.g. my-llm-server or user@host
# local (host) side of the forward; defaults mirror the LLAMA_* knobs
SSH_FORWARD_LOCAL_BIND ?= $(LLAMA_HOST_BIND)
SSH_FORWARD_LOCAL_PORT ?= $(LLAMA_HOST_PORT)
# remote side, as seen from the ssh server (the llama.cpp server there)
SSH_FORWARD_REMOTE_HOST ?= localhost
SSH_FORWARD_REMOTE_PORT ?= $(LLAMA_HOST_PORT)
# optional overrides (empty = ssh defaults / ~/.ssh/config)
SSH_FORWARD_USER ?=
SSH_FORWARD_PORT ?=
SSH_FORWARD_IDENTITY_FILE ?=
SSH_FORWARD_SSH_DIR ?= $(HOME)/.ssh
# host UID + GID mapping
SSH_FORWARD_AGENT_UID?=$(shell id -u)
SSH_FORWARD_AGENT_GID?=$(shell id -g)
# extra `ssh -o` options (space separated); keepalive + fail-fast on bind errors
SSH_FORWARD_OPTIONS ?= -o ServerAliveInterval=30 -o ServerAliveCountMax=3 -o ExitOnForwardFailure=yes -o BatchMode=yes
# raw extra ssh args (space separated, e.g. -J jump-host -v); appended last
SSH_FORWARD_EXTRA_ARGS ?=

export SSH_FORWARD_TARGET SSH_FORWARD_LOCAL_BIND SSH_FORWARD_LOCAL_PORT \
	SSH_FORWARD_REMOTE_HOST SSH_FORWARD_REMOTE_PORT SSH_FORWARD_USER \
	SSH_FORWARD_PORT SSH_FORWARD_IDENTITY_FILE SSH_FORWARD_SSH_DIR \
	SSH_FORWARD_AGENT_UID SSH_FORWARD_AGENT_GID \
	SSH_FORWARD_OPTIONS SSH_FORWARD_EXTRA_ARGS
