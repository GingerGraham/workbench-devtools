#!/usr/bin/env bash
# shell/mise.sh — workbench-devtools
# mise activation. Registered at tier: tools. Self-guards on `command -v mise`
# (D151): a missing command would reach the distro's command-not-found
# handler at every shell start.
#
# WORKBENCH_MISE_ACTIVATE (settings.sh):
#   shims (default)  put mise's shim directory on PATH. No prompt hook, so it
#                    sits alongside direnv, which workbench-git uses for every
#                    project's environment. mise documents running its prompt
#                    hook together with direnv's as unsupported.
#   full             `mise activate <shell>`: a prompt hook that also loads
#                    [env] from mise.toml into the shell. For hosts without
#                    direnv.
#   off              mise is installed but not activated here.
# A non-interactive shell (a script, `zsh -c`, ssh host command) gets shims
# even under `full`: there is no prompt for the hook to run on.
# An activation already present in this shell (your rc file, another setup)
# is not repeated.

if ! command -v mise &>/dev/null; then
    log_debug "mise: not installed — no activation ('wb tools install mise')"
elif typeset -f _mise_hook >/dev/null 2>&1; then
    log_debug "mise: already activated in this shell — skipping"
else
    _wb_mise_mode="${WORKBENCH_MISE_ACTIVATE:-shims}"
    case "${_wb_mise_mode}" in
        shims|full|off) ;;
        *)
            log_warn "mise: WORKBENCH_MISE_ACTIVATE='${_wb_mise_mode}' isn't shims, full or off — using shims"
            _wb_mise_mode="shims"
            ;;
    esac

    # A prompt hook has no prompt to run on in a script or `zsh -c`: it would
    # set PATH once for the starting folder and then never again. Shims
    # resolve per command, so a non-interactive shell always gets them.
    if [[ "${_wb_mise_mode}" == "full" && $- != *i* ]]; then
        log_debug "mise: not an interactive shell — using shims instead of full"
        _wb_mise_mode="shims"
    fi

    if [[ "${_wb_mise_mode}" == "off" ]]; then
        log_debug "mise: activation off (WORKBENCH_MISE_ACTIVATE=off)"
    else
        case "${WORKBENCH_SHELL}" in
            bash|zsh)
                # Captured, then evaluated only when there is output (D94).
                # Two explicit calls rather than an unquoted flag variable:
                # zsh does not word-split a variable.
                if [[ "${_wb_mise_mode}" == "full" ]]; then
                    _wb_mise_init="$(mise activate "${WORKBENCH_SHELL}" 2>/dev/null)"
                else
                    _wb_mise_init="$(mise activate "${WORKBENCH_SHELL}" --shims 2>/dev/null)"
                fi
                if [[ -n "${_wb_mise_init}" ]]; then
                    eval "${_wb_mise_init}"
                    log_debug "mise: activated (${_wb_mise_mode}, shell=${WORKBENCH_SHELL})"
                fi
                unset _wb_mise_init
                ;;
            *)
                log_warn "mise: unsupported shell '${WORKBENCH_SHELL}' — skipping activation"
                ;;
        esac
    fi
    unset _wb_mise_mode
fi
