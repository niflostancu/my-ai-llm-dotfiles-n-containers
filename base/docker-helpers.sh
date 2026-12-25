#!/bin/bash
# Docker agent run helpers

# container-side user name (mapped to the host UID/GID by docker_add_volume)
DOCKER_USERNAME=${DOCKER_USERNAME:-agent}

# returns 0 if $1 is inside $HOME
function is_inside_home() {
    case "$1" in
        "$HOME"|"$HOME"/*) return 0;;
    esac
    return 1
}

# Project name from the cwd path: dash-separated slugs of the last 3 path
# components, each truncated to 7 chars. $HOME is stripped when the path is
# inside it; outside $HOME the absolute path is used (root stripped).
#   ~/Didactic/ISC/vm  -> didacti-isc-vm
#   ~/work/myproj      -> work-myproj
#   /opt/a/proj        -> opt-a-proj (last 3 absolute components)
# Returns 1 for $HOME itself, /, or non-absolute paths (caller falls back to
# "unknown").
function get_project_name() {
    local dir="${1:-$PWD}" rel part slug
    dir=${dir%/}
    [[ -z "$dir" || "$dir" == "$HOME" ]] && return 1
    case "$dir" in
        "$HOME"/*) rel=${dir#"$HOME"/} ;;
        /*) rel=${dir#/} ;;
        *) return 1 ;;
    esac
    local IFS=/
    local -a parts=()
    read -r -a parts <<< "$rel"
    local start=0
    (( ${#parts[@]} > 3 )) && start=$(( ${#parts[@]} - 3 ))
    local -a out=()
    for part in "${parts[@]:$start}"; do
        slug=$(printf '%s' "$part" | tr '[:upper:]' '[:lower:]' |
            sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//')
        slug=${slug:0:7}
        slug=${slug%-}
        [[ -n "$slug" ]] && out+=("$slug")
    done
    (( ${#out[@]} )) || return 1
    local IFS=-
    printf '%s\n' "${out[*]}"
}

function docker_add_volume() {
    local hostpath="$1" vol="$2" flags="${3:-}"
    mkdir -p "$hostpath"
    # apply docker auto-created volume owner fix if hostpath inside home
    if is_inside_home "$hostpath"; then
        local exp_uids
        exp_uids="$(id -u):$(id -g)"
        if [[ "$(stat -c '%u:%g' "$hostpath")" != "$exp_uids" ]]; then
            sudo chown "$exp_uids" "$hostpath"
        fi
        if [[ -z "$vol" ]]; then
            vol="/home/$DOCKER_USERNAME${hostpath#"$HOME"}"
        fi
    fi
    [[ -n "$vol" ]] || vol="$hostpath"
    DOCKER_ARGS+=(-v "${hostpath}:${vol}${flags:+":$flags"}")
}

# Add a -v/--volume spec via docker_add_volume, keeping the docker CLI syntax:
# bare host path -> docker_add_volume "$spec" (~ -> /home/<user>, else 1:1);
# source:target[:flags] -> docker_add_volume source target flags for path
# sources; target % copies the exact host path, like the 1:1 WORKDIR mount.
# Named volumes (no slash) pass through raw; docker_add_volume's mkdir -p /
# chown must not touch them. (Repeatable: one -v per volume.)
function docker_add_volume_arg() {
	local spec="$1" host vol="" flags="" rest
	if [[ "$spec" == *:* ]]; then
		host=${spec%%:*}
		rest=${spec#*:}
		vol=${rest%%:*}
		[[ "$rest" == *:* ]] && flags=${rest#*:}
	else
		host=$spec
	fi
	# the shell only expands ~ at word start; accept a quoted one too
	# shellcheck disable=SC2088 # quoted on purpose: match a literal ~
	case "$host" in
	    "~") host=$HOME ;;
	    "~/"*) host=$HOME/${host:2} ;;  # ${host#~/} would tilde-expand the pattern itself
	esac
	case "$host" in
	    */*) [[ "$host" != /* ]] && host="$PWD/$host" ;;
	    *) DOCKER_ARGS+=(-v "$spec"); return ;;
	esac
	# % = copy the host path verbatim (~/Documents/x -> /home/<host-user>/Documents/x)
	[[ "$vol" == "%" ]] && vol="$host"
	[[ -e "$host" && ! -d "$host" ]] && {
	    DOCKER_ARGS+=(-v "${host}:${vol}${flags:+":$flags"}"); return; }
	docker_add_volume "$host" "$vol" "$flags"
}

