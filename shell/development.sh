#!/usr/bin/env bash
# shell/development.sh — workbench-devtools
# Cross-cutting dev-environment PATH/env wiring: Go, Python (uv/pyenv), Node
# (nvm), Cargo, asdf. Registered at tier: env
# (workbench.yml) — runs early, alongside workbench-core's own env
# tier, so these exports are in place before tools/platform/distro/lazy
# tiers load.
#
# Ported from workbench-precursor's shell/config/env/20-development.sh.
#
# tenv's auto-install is not forced on here: it is opt-in, as workbench-iac
# says. `export TENV_AUTO_INSTALL=true` in
# ~/.config/workbench/local/settings.sh to turn it on.
#
# tfenv is no longer wired up here: workbench doesn't manage it (workbench-core
# docs/decisions-log.md D103). `wb tools install terraform` (workbench-iac)
# installs terraform directly, and `wb tools install tenv` installs tenv. To
# keep using tfenv, put ~/.tfenv/bin on PATH in
# ~/.config/workbench/local/settings.sh.
#
# WORKBENCH_SHELL replaces DOTFILES_SHELL (Core API rename,
# contracts/core-api.md).
#
# _dotfiles_init_python_manager is intentionally NOT auto-invoked here.
# In the precursor, loader.sh called it explicitly *after* sourcing
# 90-local.sh (local overrides), so a user's DOTFILES_PYTHON_MANAGER
# setting could still steer it. workbench-core's loader has no equivalent
# "run this after local overrides" hook for module-registered content — only
# core's own dedupe-path gets that special post-tier treatment (D19-adjacent;
# see ARCHITECTURE.md). Rather than force a hook into the engine for one
# module's one function, this is left as a function a user opts into calling
# themselves, from their own ~/.config/workbench/local/settings.sh, after
# setting WORKBENCH_PYTHON_MANAGER there:
#
#   WORKBENCH_PYTHON_MANAGER=pyenv
#   command -v _dotfiles_init_python_manager &>/dev/null && _dotfiles_init_python_manager
#
# The `command -v` guard matters: the loader sources settings.sh twice, once
# before the module tiers (when this function doesn't exist yet, so the
# guard skips it) and again after them (when it runs).
#
# If this pattern turns out to be needed by other modules too, promoting a
# generic post-local-overrides hook to the Core API is the right fix —
# log it as a new decision in workbench-core's ARCHITECTURE.md §12 rather
# than reinventing it per-module.

# _wb_dev_path_append <dir>
# Adds a directory the user owns (~/go/bin, ~/.pyenv/bin, ~/.cargo/bin) to
# the END of PATH, and only when it isn't there already. At the front, a
# directory a user-level installer writes into would shadow /usr/bin: a
# rogue `ls` or `sudo` dropped there wins. An entry that is already on PATH
# keeps whatever position the user's own startup files gave it.
# /usr/local/go/bin stays at the front: it is root-owned and put there on
# purpose, so a newer Go than the distro's wins.
_wb_dev_path_append() {
    [[ -d "$1" ]] || return 0
    case ":${PATH}:" in
        *":$1:"*) ;;
        *) PATH="${PATH:+${PATH}:}$1" ;;
    esac
}

# ── Go ──
if [[ -d "${HOME}/go" ]]; then
    export GOPATH="${HOME}/go"
    _wb_dev_path_append "${GOPATH}/bin"
fi
[[ -d "/usr/local/go/bin" ]] && PATH="/usr/local/go/bin:${PATH}"

# ── Python: uv / pyenv ──
# WORKBENCH_PYTHON_MANAGER (set in ~/.config/workbench/local/settings.sh):
# auto|uv|pyenv|both
if [[ -d "${HOME}/.pyenv" ]]; then
    export PYENV_ROOT="${HOME}/.pyenv"
    _wb_dev_path_append "${PYENV_ROOT}/bin"
fi

_dotfiles_init_python_manager() {
    local uv_present=false
    command -v uv &>/dev/null && uv_present=true
    if [[ "${uv_present}" == "true" ]]; then
        export UV_TOOL_BIN_DIR="${HOME}/.local/bin"
    fi
    local manager="${WORKBENCH_PYTHON_MANAGER:-auto}"
    local init_pyenv_shims=false
    case "${manager}" in
        uv)         ;;
        pyenv|both) init_pyenv_shims=true ;;
        *)          [[ "${uv_present}" == "false" ]] && init_pyenv_shims=true ;;
    esac
    [[ -d "${HOME}/.pyenv" ]] && command -v pyenv &>/dev/null || return 0
    if [[ "${init_pyenv_shims}" == "true" ]]; then
        eval "$(pyenv init - "${WORKBENCH_SHELL:-bash}")"
        if pyenv commands 2>/dev/null | grep -q virtualenv-init; then
            eval "$(pyenv virtualenv-init -)"
        fi
        log_debug "python manager: pyenv (WORKBENCH_PYTHON_MANAGER=${manager}, uv present=${uv_present})"
    else
        log_debug "python manager: uv (pyenv shims not initialised — WORKBENCH_PYTHON_MANAGER=${manager})"
    fi
}

# ── Node / nvm ──
export NVM_DIR="${NVM_DIR:-${HOME}/.nvm}"

# nvm/node/npm/npx below are only ever defined once the nvm.sh presence
# check passes, but get-devtools-functions' static-grep listing can't see
# that runtime guard, so without a predicate it would list all four even on
# hosts without nvm installed. _nvm_present is defined unconditionally,
# ahead of the guard, so it exists (and correctly says "unavailable") on a
# host without nvm. It is wired to those names in shell/devtools.sh
# (tier: tools): _wb_alias_availability is Core API from core's own
# core-tier files, which aren't loaded yet when this env-tier file runs —
# calling it here printed "command not found" on every shell start
# (workbench-core docs/decisions-log.md D94).
_nvm_present() { [[ -s "${NVM_DIR}/nvm.sh" ]]; }

# _wb_nvm_default_bin
# Prints the bin directory of the Node that nvm.sh activates on load (the
# `default` alias), without sourcing nvm.sh, or nothing when there is no
# default, it is `system`, or the version it names isn't installed. Follows
# alias files the way nvm does (alias/default -> alias/lts/* ->
# alias/lts/jod -> v22.20.0, at most 5 hops). A partial version (22, 22.11)
# or node/stable picks the highest installed match, numerically.
# Sourced by bash and zsh: no globs (zsh errors on no match), only `find`.
_wb_nvm_default_bin() {
    local target="" next="" hops=0 versions_dir="${NVM_DIR}/versions/node" want="" best=""
    [[ -r "${NVM_DIR}/alias/default" ]] || return 0
    read -r target < "${NVM_DIR}/alias/default" || true
    [[ -n "${target}" ]] || return 0
    while [[ "${hops}" -lt 5 && -f "${NVM_DIR}/alias/${target}" ]]; do
        next=""
        read -r next < "${NVM_DIR}/alias/${target}" || true
        [[ -n "${next}" && "${next}" != "${target}" ]] || return 0
        target="${next}"
        hops=$((hops + 1))
    done
    target="${target#v}"
    case "${target}" in
        node|stable) want="" ;;
        [0-9]*)      want="${target}" ;;
        *)           return 0 ;;
    esac
    if [[ -n "${want}" && -d "${versions_dir}/v${want}/bin" ]]; then
        printf '%s\n' "${versions_dir}/v${want}/bin"
        return 0
    fi
    [[ -d "${versions_dir}" ]] || return 0
    best="$(command find "${versions_dir}" -mindepth 1 -maxdepth 1 -type d -name 'v*' 2>/dev/null \
        | sed 's|.*/v||' \
        | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' \
        | awk -v want="${want}" 'want == "" || $0 == want || index($0, want ".") == 1' \
        | sort -t. -k1,1n -k2,2n -k3,3n \
        | tail -n 1)"
    if [[ -n "${best}" && -d "${versions_dir}/v${best}/bin" ]]; then
        printf '%s\n' "${versions_dir}/v${best}/bin"
    fi
    return 0
}

# Skip the stubs when nvm is already active in this shell — the user's own rc
# sourced it (possibly from a different NVM_DIR than ${NVM_DIR} here), so a
# real `nvm` function exists and node's bin directory is on PATH. Stubs would
# replace that loaded `nvm` and shadow the real `node` until first use.
# Detected by a defined `nvm` function, or a non-empty NVM_BIN (which nvm.sh
# exports once a version is in use). `declare -f`, never `declare -F`: this
# file is also sourced by zsh, where `declare -F nvm` does not test for a
# function — it succeeds and creates a float variable named `nvm`.
if [[ -s "${NVM_DIR}/nvm.sh" ]] \
    && ! declare -f nvm >/dev/null 2>&1 \
    && [[ -z "${NVM_BIN:-}" ]]; then
    _load_nvm() {
        for _nvm_fn in nvm node npm npx yarn pnpm; do
            declare -f "${_nvm_fn}" &>/dev/null && unset -f "${_nvm_fn}"
        done
        unset _nvm_fn
        # shellcheck disable=SC1091
        source "${NVM_DIR}/nvm.sh"
        # shellcheck disable=SC1091
        [[ -s "${NVM_DIR}/bash_completion" ]] && source "${NVM_DIR}/bash_completion"
    }
    nvm()  { _load_nvm; nvm  "$@"; }
    node() { _load_nvm; node "$@"; }
    npm()  { _load_nvm; npm  "$@"; }
    npx()  { _load_nvm; npx  "$@"; }

    # The stubs load nvm on first use, but tools installed with
    # `npm install -g` (bw, copilot) live in the default Node's bin
    # directory, which nothing puts on PATH until then: they were "command
    # not found", and their installed-<name> predicates said not installed
    # (workbench-core D147). Add it now, without sourcing nvm.sh.
    #
    # At the FRONT, unlike _wb_dev_path_append's user-owned directories,
    # because that is where nvm.sh puts it on load: a global tool's
    # `#!/usr/bin/env node` then finds this Node rather than an older distro
    # one, and nvm's own `nvm use` replaces this entry in place. (Its
    # nvm_change_path prepends a second copy when a system bin directory
    # comes before the first nvm entry, so an appended entry would be
    # duplicated on first use.) Only when missing, so a reload adds nothing.
    _wb_nvm_bin="$(_wb_nvm_default_bin)"
    if [[ -n "${_wb_nvm_bin}" ]]; then
        case ":${PATH}:" in
            *":${_wb_nvm_bin}:"*) ;;
            *) PATH="${_wb_nvm_bin}${PATH:+:${PATH}}" ;;
        esac
    fi
    unset _wb_nvm_bin
fi

# ── Cargo (Rust) ──
_wb_dev_path_append "${HOME}/.cargo/bin"

# ── asdf ──
# shellcheck disable=SC1091
[[ -s "${HOME}/.asdf/asdf.sh" ]] && source "${HOME}/.asdf/asdf.sh"

unset -f _wb_dev_path_append _wb_nvm_default_bin
export PATH
