#!/bin/bash
# Docker agent run helpers

# container-side user name (mapped to the host UID/GID by docker_add_volume)
DOCKER_USERNAME=${DOCKER_USERNAME:-agent}

declare -ag PROJECT_ROOT_NAMES=(
    ".git" ".svn" ".hg" ".bzr" "Makefile"
    "Cargo.toml" "package.json" "go.mod"
    "pyproject.toml" "setup.py" "requirements.txt"
    "composer.json" "Gemfile" "CMakeLists.txt"
    "pom.xml" "build.gradle" "build.sbt"
)

# returns 0 if $1 is inside $HOME
function is_inside_home() {
    case "$1" in
        "$HOME"|"$HOME"/*) return 0;;
    esac
    return 1
}

# returns 0 if the given directory is a project root
function is_project_root() {
    for n in "${PROJECT_ROOT_NAMES[@]}"; do
        if [[ -e "$1/$n" ]]; then return 0; fi
    done
    return 1
}

# extracts the project name from current working directory
function get_project_name() {
    local dir="${1:-$PWD}"
    # walk up to the project root
    while [[ -n $dir && $dir != / ]] && is_inside_home "$dir" && ! is_project_root "$dir"; do
        dir=$(dirname "$dir")
    done
    [[ $dir == '/' ]] && return 1
    local base sub
    base=$(basename "$dir")
    sub=$(realpath -q --relative-to="$dir" "$PWD")
    # strip leading './'
    sub=${sub#./}
    if [[ -n "$sub" && "$sub" != "." ]]; then
        sub=${sub//\//_}
        echo "${base}_${sub}"
    else
        echo "$base"
    fi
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

