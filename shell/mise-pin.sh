#!/usr/bin/env bash
# shell/mise-pin.sh — workbench-devtools
# mise-pin / mise-unpin: hold mise on one release without remembering a
# variable. Registered at tier: tools; nothing runs at source time except
# function definitions.
#
# A pin is the line  export WORKBENCH_MISE_VERSION="v2026.12.0"  in this
# module's overrides file (~/.config/workbench/local/overrides/devtools.sh).
# Three things then hold it:
#   - install-mise (shell/installers.sh, run by `wb tools install|upgrade`)
#     installs the pinned release, whichever way mise moved on since;
#   - the self-update instructions file install-mise writes next to
#     ~/.local/bin/mise makes `mise self-update` refuse and name the pin;
#   - mise's automatic updates read the same file and stay off.
# `wb tools` installers only see WORKBENCH_* variables (read from the
# overrides and settings files by `wb` itself), which is why the variable
# carries that prefix.
#
# Written for bash 3.2 and zsh: no arrays, no `local` inside a loop, no
# variable called path or status (zsh ties them to PATH and the exit code),
# and external tools that a host alias could change are called as
# `command <tool>` (workbench-core D110).
#
# installers.sh is the only file `wb tools` sources, so the few rules both
# files need are written twice: the version pattern, the ownership check and
# the instructions-file marker. tests/check-mise-pin.sh fails if they drift.

# ── The overrides file ───────────────────────────────────────────────────────
# Same behaviour as workbench-shell's _shell_override_set/_shell_override_unset,
# devtools-prefixed: modules stand alone, so this does not call into it.

# _devtools_overrides_file
_devtools_overrides_file() {
    printf '%s\n' "${WORKBENCH_OVERRIDES_DIR:-${XDG_CONFIG_HOME:-${HOME}/.config}/workbench/local/overrides}/devtools.sh"
}

# _devtools_override_get <VARIABLE>
# The value of an `export VARIABLE="…"` line in the overrides file, or
# nothing. Reads the file as text; never sources it.
_devtools_override_get() {
    local file
    file="$(_devtools_overrides_file)"
    [[ -f "${file}" ]] || return 0
    _DEVTOOLS_OVR_VAR="$1" awk '
        index($0, "export " ENVIRON["_DEVTOOLS_OVR_VAR"] "=") == 1 {
            v = substr($0, length("export " ENVIRON["_DEVTOOLS_OVR_VAR"] "=") + 1)
            gsub(/^"|"$/, "", v); print v; exit
        }
    ' "${file}"
}

# _devtools_override_set <VARIABLE> <value>
# Makes `export VARIABLE="value"` a line of the overrides file: replaces it
# when present, appends it when not. A commented example is not a match.
# Creates the file (and its folder) when missing.
_devtools_override_set() {
    local variable="$1" value="$2" file tmp rc
    file="$(_devtools_overrides_file)"
    mkdir -p "$(dirname "${file}")" || return 1
    touch "${file}" || return 1
    if grep -q "^export ${variable}=" "${file}" 2>/dev/null; then
        tmp="$(mktemp)" || return 1
        _DEVTOOLS_OVR_VAR="${variable}" _DEVTOOLS_OVR_VALUE="${value}" awk '
            index($0, "export " ENVIRON["_DEVTOOLS_OVR_VAR"] "=") == 1 {
                print "export " ENVIRON["_DEVTOOLS_OVR_VAR"] "=\"" ENVIRON["_DEVTOOLS_OVR_VALUE"] "\""
                next
            }
            { print }
        ' "${file}" > "${tmp}" && command cat "${tmp}" > "${file}"
        rc=$?
        rm -f "${tmp}"
        return "${rc}"
    fi
    printf '\nexport %s="%s"\n' "${variable}" "${value}" >> "${file}"
}

# _devtools_override_unset <VARIABLE>
_devtools_override_unset() {
    local variable="$1" file tmp rc
    file="$(_devtools_overrides_file)"
    [[ -f "${file}" ]] || return 0
    grep -q "^export ${variable}=" "${file}" 2>/dev/null || return 0
    tmp="$(mktemp)" || return 1
    _DEVTOOLS_OVR_VAR="${variable}" awk '
        index($0, "export " ENVIRON["_DEVTOOLS_OVR_VAR"] "=") == 1 { next }
        { print }
    ' "${file}" > "${tmp}" && command cat "${tmp}" > "${file}"
    rc=$?
    rm -f "${tmp}"
    return "${rc}"
}

# _devtools_settings_sets <VARIABLE>
# True when settings.sh has an uncommented assignment of VARIABLE, which
# would win over the overrides file (D48). Prints the matching line number.
_devtools_settings_sets() {
    local file
    file="${XDG_CONFIG_HOME:-${HOME}/.config}/workbench/local/settings.sh"
    [[ -f "${file}" ]] || return 1
    grep -nE "^[[:space:]]*(export[[:space:]]+)?$1=" "${file}" 2>/dev/null | head -1 | cut -d: -f1 | grep .
}

# ── Rules shared with shell/installers.sh ────────────────────────────────────

# _mise_pin_version_regex — what a mise release tag looks like. Identical to
# _MISE_VERSION_RE in shell/installers.sh, so a pin that mise-pin accepts is
# one install-mise accepts.
_mise_pin_version_regex() {
    printf '%s\n' '^v?[0-9]{4}\.[0-9]+\.[0-9]+$'
}

# _mise_pin_normalise <text>
# Prints <text> with a leading v. Non-zero when it isn't a mise release tag.
_mise_pin_normalise() {
    local text="$1" regex
    regex="$(_mise_pin_version_regex)"
    grep -Eq "${regex}" <<< "${text}" || return 1
    printf 'v%s\n' "${text#v}"
}

# _mise_pin_marker — first line of the instructions file install-mise writes.
# Identical to _MISE_PIN_MARKER in shell/installers.sh.
_mise_pin_marker() {
    printf '%s\n' '# Managed by workbench-devtools (mise-pin). mise-unpin removes this file.'
}

# _mise_pin_instructions_file — where mise looks for update instructions, for
# ~/.local/bin/mise (the install prefix is two levels above the binary).
_mise_pin_instructions_file() {
    printf '%s\n' "${HOME}/.local/lib/mise/mise-self-update-instructions.toml"
}

# _mise_pin_which — the mise program file on PATH, or nothing. A shell
# function called mise (what `mise activate` defines) doesn't count.
_mise_pin_which() {
    if [[ -n "${ZSH_VERSION:-}" ]]; then
        whence -p mise 2>/dev/null
    else
        type -P mise 2>/dev/null
    fi
}

# _mise_pin_owner
# none (no mise anywhere), release (~/.local/bin/mise), brew, pacman or
# other:<path>. The same rules as _mise_owner in shell/installers.sh.
_mise_pin_owner() {
    local program
    if [[ -e "${HOME}/.local/bin/mise" ]]; then
        printf 'release\n'
        return 0
    fi
    program="$(_mise_pin_which)"
    if [[ -z "${program}" ]]; then
        printf 'none\n'
    elif command -v brew &>/dev/null && brew list mise &>/dev/null; then
        printf 'brew\n'
    elif command -v pacman &>/dev/null && pacman -Qo "${program}" &>/dev/null; then
        printf 'pacman\n'
    else
        printf 'other:%s\n' "${program}"
    fi
}

# _mise_pin_installed_version — the version of ~/.local/bin/mise, or nothing.
_mise_pin_installed_version() {
    [[ -x "${HOME}/.local/bin/mise" ]] || return 0
    "${HOME}/.local/bin/mise" --version 2>/dev/null | awk 'NR == 1 { print $1; exit }'
}

# _mise_pin_version_cmp <a> <b> — prints -1, 0 or 1 for YYYY.M.P versions.
_mise_pin_version_cmp() {
    local a="${1#v}" b="${2#v}" a1 a2 a3 b1 b2 b3 rank_a rank_b
    IFS=. read -r a1 a2 a3 <<< "${a}"
    IFS=. read -r b1 b2 b3 <<< "${b}"
    a1="${a1//[!0-9]/}"; a2="${a2//[!0-9]/}"; a3="${a3//[!0-9]/}"
    b1="${b1//[!0-9]/}"; b2="${b2//[!0-9]/}"; b3="${b3//[!0-9]/}"
    rank_a=$(( 10#${a1:-0} * 100000000 + 10#${a2:-0} * 10000 + 10#${a3:-0} ))
    rank_b=$(( 10#${b1:-0} * 100000000 + 10#${b2:-0} * 10000 + 10#${b3:-0} ))
    if (( rank_a < rank_b )); then
        printf '%s\n' "-1"
    elif (( rank_a > rank_b )); then
        printf '%s\n' "1"
    else
        printf '%s\n' "0"
    fi
}

# _mise_pin_epoch <iso8601-Z> — GNU date, then BSD date; non-zero if neither.
_mise_pin_epoch() {
    date -u -d "$1" +%s 2>/dev/null \
        || date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$1" +%s 2>/dev/null
}

# ── Helpers for the two commands ─────────────────────────────────────────────

# True when a person can be asked: /dev/tty opens.
_mise_pin_have_tty() {
    { : </dev/tty; } 2>/dev/null
}

_mise_pin_usage() {
    command cat <<'EOF'
Usage: mise-pin [<version> | --current | --show | --help]

  (no argument)  pick one of the recent mise releases from a list (needs a
                 terminal), pin it and install it
  <version>      pin that release, such as 2026.12.0 or v2026.12.0, and
                 install it
  --current      pin the version that is installed now; downloads nothing
  --show         print the pin, where it is stored and the installed version

A pin holds against `wb tools upgrade mise`, `mise self-update` and mise's
automatic updates. `mise-unpin` removes it.
EOF
}

# _mise_pin_blocked_by_settings — when settings.sh sets WORKBENCH_MISE_VERSION
# it wins over the overrides file (D48), so a value written there would do
# nothing. Prints the file and line, and returns 0, when that is the case.
_mise_pin_blocked_by_settings() {
    local line
    line="$(_devtools_settings_sets WORKBENCH_MISE_VERSION)" || return 1
    log_error "$1: settings.sh sets WORKBENCH_MISE_VERSION, which wins over $1 — change or remove it there"
    log_error "$1: ${XDG_CONFIG_HOME:-${HOME}/.config}/workbench/local/settings.sh, line ${line}"
    return 0
}

# _mise_pin_refuse_other_owner <owner> — a pin needs workbench's own install.
_mise_pin_refuse_other_owner() {
    case "$1" in
        brew)
            log_error "mise-pin: mise is installed by Homebrew, which cannot install a chosen version."
            log_error "mise-pin: run 'brew uninstall mise', then 'mise-pin <version>'." ;;
        pacman)
            log_error "mise-pin: mise is installed by pacman, which cannot install a chosen version."
            log_error "mise-pin: run 'sudo pacman -R mise', then 'mise-pin <version>'." ;;
        other:*)
            log_error "mise-pin: the mise at ${1#other:} was not installed by workbench, so it cannot be held on one release."
            log_error "mise-pin: remove it with whatever installed it, then run 'mise-pin <version>'." ;;
        *)
            return 1 ;;
    esac
    return 0
}

# _mise_pin_release_rows <releases-json>
# One line per stable release, newest first: <tag> TAB <published date> TAB
# <note>. The note is installed, pinned, under 24h old, or empty.
_mise_pin_release_rows() {
    local releases_json="$1"
    local extracted key value tag draft prerelease installed pinned note now epoch
    installed="$(_mise_pin_installed_version)"
    pinned="$(_devtools_override_get WORKBENCH_MISE_VERSION)"
    now="$(date -u +%s)"
    extracted="$(printf '%s\n' "${releases_json}" \
        | grep -oE '"(tag_name|draft|prerelease|published_at)": *("[^"]*"|true|false|null)' \
        | sed -E 's/^"([a-z_]+)": *"?([^"]*)"?$/\1 \2/')"
    tag=""; draft=""; prerelease=""
    while read -r key value; do
        case "${key}" in
            tag_name)
                tag="${value}"; draft=""; prerelease="" ;;
            draft)
                draft="${value}" ;;
            prerelease)
                prerelease="${value}" ;;
            published_at)
                [[ -n "${tag}" && "${draft}" == "false" && "${prerelease}" == "false" ]] || continue
                note=""
                if [[ -n "${installed}" && "${tag#v}" == "${installed}" ]]; then
                    note="installed"
                elif [[ -n "${pinned}" && "${tag}" == "${pinned}" ]]; then
                    note="pinned"
                elif epoch="$(_mise_pin_epoch "${value}")" && (( now - epoch < 86400 )); then
                    note="under 24h old"
                fi
                printf '%s\t%s\t%s\n' "${tag}" "${value%%T*}" "${note}"
                ;;
        esac
    done <<< "${extracted}"
}

# _mise_pin_release_exists <tag>
# 0 when GitHub has the release. 1 when it does not (404). 2 on any other
# failure, which is reported here.
_mise_pin_release_exists() {
    local tag="$1" code rc
    code="$(curl -fsS -o /dev/null -w '%{http_code}' "https://api.github.com/repos/jdx/mise/releases/tags/${tag}" 2>/dev/null)"
    rc=$?
    if [[ "${rc}" -eq 0 ]]; then
        return 0
    fi
    if [[ "${rc}" -eq 22 && ( -z "${code}" || "${code}" == "404" ) ]]; then
        return 1
    fi
    if [[ "${rc}" -eq 22 ]]; then
        log_error "mise-pin: GitHub answered HTTP ${code} when asked for release ${tag} (API rate limit?) — try again later"
    else
        log_error "mise-pin: could not reach GitHub to check release ${tag} (network error ${rc})"
    fi
    return 2
}

# _mise_pin_remove_instructions
# Removes the instructions file only when its first line is workbench's
# marker, and its folder only when that leaves it empty.
_mise_pin_remove_instructions() {
    local file first="" marker
    file="$(_mise_pin_instructions_file)"
    [[ -f "${file}" ]] || return 0
    marker="$(_mise_pin_marker)"
    { IFS= read -r first < "${file}"; } 2>/dev/null
    if [[ "${first}" != "${marker}" ]]; then
        log_warn "mise-unpin: ${file} wasn't written by workbench — leaving it"
        return 0
    fi
    rm -f "${file}"
    rmdir "$(dirname "${file}")" 2>/dev/null || true
    return 0
}

# _mise_pin_restore <previous-pin-or-empty>
# Puts the pin back as it was, in the overrides file and in this shell.
_mise_pin_restore() {
    if [[ -n "$1" ]]; then
        _devtools_override_set WORKBENCH_MISE_VERSION "$1"
        export WORKBENCH_MISE_VERSION="$1"
    else
        _devtools_override_unset WORKBENCH_MISE_VERSION
        unset WORKBENCH_MISE_VERSION
    fi
}

# _mise_pin_apply <tag>
# Writes the pin, installs, and puts the pin back if the install fails.
_mise_pin_apply() {
    local tag="$1" previous installed answer rc
    installed="$(_mise_pin_installed_version)"
    previous="$(_devtools_override_get WORKBENCH_MISE_VERSION)"

    if [[ "${previous}" == "${tag}" && -n "${installed}" && "${installed}" == "${tag#v}" ]]; then
        log_info "mise is already pinned to ${tag}"
    elif [[ -n "${installed}" && "$(_mise_pin_version_cmp "${installed}" "${tag}")" == "1" ]] && _mise_pin_have_tty; then
        _read_prompt "Replace mise ${installed} with older ${tag}? [y/N]: " answer
        case "${answer}" in
            y|Y|yes|YES|Yes) ;;
            *) log_info "No change"; return 1 ;;
        esac
    fi

    if ! _devtools_override_set WORKBENCH_MISE_VERSION "${tag}"; then
        log_error "mise-pin: could not write $(_devtools_overrides_file)"
        return 1
    fi
    export WORKBENCH_MISE_VERSION="${tag}"

    # install-mise reads the pin, downloads and verifies the release when it
    # is not the installed one, and writes the self-update instructions file.
    WORKBENCH_MISE_VERSION="${tag}" wb tools install mise
    rc=$?
    if [[ "${rc}" -ne 0 ]]; then
        _mise_pin_restore "${previous}"
        log_error "mise-pin: install failed — pin left as it was"
        return "${rc}"
    fi
    log_info "mise pinned to ${tag}. 'mise self-update' and 'wb tools upgrade mise' stay on it; 'mise-unpin' to follow releases."
}

# _mise_pin_show — what is pinned, where, and what is installed. No network.
_mise_pin_show() {
    local line value file installed instructions first marker
    file="$(_devtools_overrides_file)"
    value="$(_devtools_override_get WORKBENCH_MISE_VERSION)"
    if line="$(_devtools_settings_sets WORKBENCH_MISE_VERSION)"; then
        printf 'Pinned: %s (set in settings.sh line %s)\n' "${WORKBENCH_MISE_VERSION:-see settings.sh}" "${line}"
    elif [[ -n "${value}" ]]; then
        printf 'Pinned: %s (in %s)\n' "${value}" "${file}"
    elif [[ -n "${WORKBENCH_MISE_VERSION:-}" ]]; then
        printf 'Pinned: %s (in the environment)\n' "${WORKBENCH_MISE_VERSION}"
    else
        printf 'Pinned: no\n'
    fi
    installed="$(_mise_pin_installed_version)"
    if [[ -n "${installed}" ]]; then
        printf 'Installed: v%s (%s/.local/bin/mise)\n' "${installed}" "${HOME}"
    else
        printf '%s\n' "Installed: no mise from workbench's install"
    fi
    instructions="$(_mise_pin_instructions_file)"
    if [[ -f "${instructions}" ]]; then
        { IFS= read -r first < "${instructions}"; } 2>/dev/null
        marker="$(_mise_pin_marker)"
        if [[ "${first}" == "${marker}" ]]; then
            printf 'Self-update: refused, by %s\n' "${instructions}"
        else
            printf 'Self-update: refused, by a file workbench did not write (%s)\n' "${instructions}"
        fi
    else
        printf 'Self-update: not blocked by workbench\n'
    fi
}

# ── Commands ─────────────────────────────────────────────────────────────────

# mise-pin [<version> | --current | --show | --help]
mise-pin() {
    local mode="pick" text="" tag="" owner="" installed="" rows="" releases_json="" picked="" rc=0 exists_rc=0

    if [[ $# -gt 1 ]]; then
        _mise_pin_usage >&2
        return 2
    fi
    case "${1:-}" in
        "")          mode="pick" ;;
        -h|--help)   _mise_pin_usage; return 0 ;;
        --show)      mode="show" ;;
        --current)   mode="current" ;;
        -*)          log_error "mise-pin: unknown option '$1'"; _mise_pin_usage >&2; return 2 ;;
        *)           mode="version"; text="$1" ;;
    esac

    if [[ "${mode}" == "show" ]]; then
        _mise_pin_show
        return 0
    fi

    _mise_pin_blocked_by_settings "mise-pin" && return 1

    owner="$(_mise_pin_owner)"
    if _mise_pin_refuse_other_owner "${owner}"; then
        return 1
    fi

    if ! command -v wb &>/dev/null; then
        log_error "mise-pin: the wb command is required"
        return 1
    fi

    case "${mode}" in
        current)
            if [[ "${owner}" != "release" ]]; then
                log_error "mise-pin: no mise from workbench's install to pin — run mise-pin <version>"
                return 1
            fi
            installed="$(_mise_pin_installed_version)"
            if ! tag="$(_mise_pin_normalise "${installed}")"; then
                log_error "mise-pin: could not read the installed version ('${installed}')"
                return 1
            fi
            ;;
        version)
            if ! tag="$(_mise_pin_normalise "${text}")"; then
                log_error "mise-pin: '${text}' isn't a mise version, such as 2026.12.0"
                return 2
            fi
            command -v curl &>/dev/null || { log_error "mise-pin: curl is required"; return 1; }
            _mise_pin_release_exists "${tag}"
            exists_rc=$?
            if [[ "${exists_rc}" -eq 1 ]]; then
                log_error "mise-pin: no mise release ${tag}"
                return 1
            elif [[ "${exists_rc}" -ne 0 ]]; then
                return 1
            fi
            ;;
        pick)
            command -v curl &>/dev/null || { log_error "mise-pin: curl is required"; return 1; }
            releases_json="$(curl -fsS "https://api.github.com/repos/jdx/mise/releases?per_page=20")" \
                || { log_error "mise-pin: could not list mise releases (network or GitHub API rate limit)"; return 1; }
            rows="$(_mise_pin_release_rows "${releases_json}")"
            if [[ -z "${rows}" ]]; then
                log_error "mise-pin: no stable mise releases found"
                return 1
            fi
            if command -v workbench_pick &>/dev/null; then
                picked="$({ printf 'Release\tPublished\tNote\n'; printf '%s\n' "${rows}"; } \
                    | workbench_pick --prompt "Pin mise to")"
                rc=$?
            else
                rc=3
            fi
            case "${rc}" in
                0)  tag="${picked}" ;;
                1)  log_info "No change"; return 1 ;;
                *)
                    _mise_pin_usage >&2
                    printf '\nRecent releases:\n' >&2
                    printf '%s\n' "${rows}" | awk -F'\t' 'NR <= 5 { print "  " $1 }' >&2
                    return 2 ;;
            esac
            if ! tag="$(_mise_pin_normalise "${tag}")"; then
                log_error "mise-pin: '${picked}' isn't a mise version"
                return 1
            fi
            ;;
    esac

    _mise_pin_apply "${tag}"
}

# mise-unpin [--help]
mise-unpin() {
    local installed pinned_in_file

    case "${1:-}" in
        "")        ;;
        -h|--help)
            command cat <<'USAGE'
Usage: mise-unpin

Removes the mise pin. mise follows releases again from the next
`wb tools upgrade mise` or `mise self-update`. The installed mise is not
changed.
USAGE
            return 0 ;;
        *)         log_error "mise-unpin: unexpected argument '$1'"; return 2 ;;
    esac

    _mise_pin_blocked_by_settings "mise-unpin" && return 1

    pinned_in_file="$(_devtools_override_get WORKBENCH_MISE_VERSION)"
    if [[ -z "${pinned_in_file}" && -z "${WORKBENCH_MISE_VERSION:-}" ]]; then
        log_info "mise isn't pinned"
        _mise_pin_remove_instructions
        return 0
    fi

    _devtools_override_unset WORKBENCH_MISE_VERSION || return 1
    unset WORKBENCH_MISE_VERSION
    _mise_pin_remove_instructions

    installed="$(_mise_pin_installed_version)"
    if [[ -n "${installed}" ]]; then
        log_info "mise unpinned. It stays at v${installed} until 'wb tools upgrade mise' or 'mise self-update'."
    else
        log_info "mise unpinned. It stays as it is until 'wb tools upgrade mise' or 'mise self-update'."
    fi
}
