#!/usr/bin/env bash
# mise completions — cached, regenerated when the mise binary changes.
#
# Unlike uv's, this does not run `mise --version` at shell start: that can make
# a (daily-cached) network check for a newer release. The binary's modification
# time decides instead. -nt follows symlinks, so a Homebrew link works too.

if command -v mise &>/dev/null; then
    case "${WORKBENCH_SHELL}" in
        bash|zsh)
            _mise_cache_dir="${XDG_CACHE_HOME:-${HOME}/.cache}/workbench/completions"
            _mise_cache="${_mise_cache_dir}/mise.${WORKBENCH_SHELL}.sh"
            _mise_bin="$(command -v mise)"

            if [[ ! -f "${_mise_cache}" || "${_mise_bin}" -nt "${_mise_cache}" ]]; then
                mkdir -p "${_mise_cache_dir}"
                mise completion "${WORKBENCH_SHELL}" 2>/dev/null > "${_mise_cache}" \
                    || rm -f "${_mise_cache}"
            fi

            # The generated zsh script calls compdef, which needs zsh's completion
            # system initialised first. Same idempotent guard as uv.sh: -C reuses
            # the existing dump, so this is a no-op once compinit has run.
            if [[ -n "${ZSH_VERSION:-}" ]] && ! command -v compdef &>/dev/null; then
                autoload -Uz compinit
                compinit -C
            fi

            # shellcheck disable=SC1090
            [[ -f "${_mise_cache}" ]] && source "${_mise_cache}"
            unset _mise_cache_dir _mise_cache _mise_bin
            ;;
    esac
fi
