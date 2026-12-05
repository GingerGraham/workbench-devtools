#!/usr/bin/env bash
# shell/workspaces.sh — workbench-devtools
# open-workspace: find and open a VS Code *.code-workspace file by Context,
# Provider and name (workbench-core docs/decisions-log.md D142). Moved from
# workbench-shell's shell/editors.sh, where it searched one directory
# (~/Development/workspaces by default).
#
# Where it looks, under the projects base (workbench-git's projects_base,
# ~/Projects without it):
#
#   <base>/workspaces/                       shared by every Context
#   <base>/<Context>/workspaces/             one Context
#   <base>/<Context>/<Provider>/workspaces/  one Context and Provider
#
# plus every directory in WORKBENCH_WORKSPACES_EXTRA_DIRS (colon-separated,
# searched recursively, like the old single directory was). Context and
# Provider come from the directory names, so this works without
# workbench-git, projects.yml or yq.
#
# Registered at tier: tools. _wb_availability_needs and workbench_complete
# come from core's core-tier files, which load after the env tier.
#
# External tools are called as `command <tool>`: a host alias for find, grep
# or sed would otherwise be baked into these functions when they're defined
# (tests/check-cd-wrapper.sh, workbench-core D110).
#
# zsh loads this file too: no array indexing (zsh counts from 1), no bare
# globs (zsh's nomatch makes an unmatched glob an error), no mapfile, and no
# variable named path (zsh ties it to PATH, even when declared local).

# The field separator in workspace records: ASCII unit separator. Not a
# whitespace character, so `read` keeps empty fields, and no Context,
# Provider (workbench-git's _git_name_ok) or file name realistically holds it.
_DEVTOOLS_WS_SEP="$(printf '\037')"

# Available when the editor it would use is installed: the one named in
# WORKBENCH_WORKSPACE_EDITOR, or else code or code-insiders.
_open-workspace-available() {
    _devtools_ws_editor >/dev/null 2>&1
}
_wb_availability_needs "VS Code (code or code-insiders, or the command in WORKBENCH_WORKSPACE_EDITOR)" open-workspace

# _devtools_ws_base — the projects base. workbench-git owns where that is
# (projects_base in ~/.config/git/projects.yml), so ask its public function
# when it's loaded; it fails without yq, and then the default is used.
_devtools_ws_base() {
    local base=""
    if command -v git-projects-base >/dev/null 2>&1; then
        base="$(git-projects-base 2>/dev/null)" || base=""
    fi
    [[ -n "${base}" ]] || base="${HOME}/Projects"
    printf '%s\n' "${base%/}"
}

# _devtools_ws_emit <group> <context> <provider> <dir> [<maxdepth>]
# Prints one record per *.code-workspace file in <dir>:
#   group SEP context SEP provider SEP name SEP path
# group orders the list: 0 shared, 1 per Context, 2 extra directories.
# Symlinked workspace files count; hidden files and directories are
# skipped. find -H, not a trailing slash, follows a symlinked <dir>: BSD
# find prints "dir//file" for "dir/".
_devtools_ws_emit() {
    local group="$1" ctx="$2" prov="$3" dir="$4" depth="${5:-1}" f name
    while IFS= read -r f; do
        [[ -n "${f}" ]] || continue
        name="$(command basename "${f}" .code-workspace)"
        printf '%s\n' "${group}${_DEVTOOLS_WS_SEP}${ctx}${_DEVTOOLS_WS_SEP}${prov}${_DEVTOOLS_WS_SEP}${name}${_DEVTOOLS_WS_SEP}${f}"
    done <<EOF
$(command find -H "${dir}" -mindepth 1 -maxdepth "${depth}" -name '.*' -prune -o \( -type f -o -type l \) -name '*.code-workspace' -print 2>/dev/null)
EOF
}

# _devtools_ws_records — every workspace, one record per line, sorted:
# shared first, then by Context, Provider and name (case-insensitive), then
# the extra directories in the order given.
_devtools_ws_records() {
    local base dir rel ctx prov extra
    base="$(_devtools_ws_base)"
    if [[ -d "${base}" ]]; then
        # Only directories named workspaces at depth 1-3, never inside a
        # repo: <base>/<Context>/<Provider>/<repo> is depth 3 and is
        # visited but not descended into. A symlinked workspaces directory
        # counts (-type l, then the -d test below).
        while IFS= read -r dir; do
            [[ -d "${dir}" ]] || continue
            rel="${dir#"${base}"/}"
            case "${rel}" in
                workspaces)
                    _devtools_ws_emit 0 "" "" "${dir}"
                    ;;
                */*/workspaces)
                    ctx="${rel%%/*}"
                    prov="${rel#*/}"
                    prov="${prov%/workspaces}"
                    _devtools_ws_emit 1 "${ctx}" "${prov}" "${dir}"
                    ;;
                */workspaces)
                    _devtools_ws_emit 1 "${rel%/workspaces}" "" "${dir}"
                    ;;
            esac
        done <<EOF
$(command find -H "${base}" -mindepth 1 -maxdepth 3 -name '.*' -prune -o \( -type d -o -type l \) -name workspaces -print 2>/dev/null)
EOF
    fi | LC_ALL=C command sort -f -t "${_DEVTOOLS_WS_SEP}" -k1,1 -k2,2 -k3,3 -k4,4

    [[ -n "${WORKBENCH_WORKSPACES_EXTRA_DIRS:-}" ]] || return 0
    while IFS= read -r extra; do
        [[ -n "${extra}" ]] || continue
        extra="${extra/#\~/${HOME}}"
        [[ -d "${extra}" ]] || continue
        _devtools_ws_emit 2 "" "" "${extra%/}" 64 \
            | LC_ALL=C command sort -f -t "${_DEVTOOLS_WS_SEP}" -k4,4
    done <<EOF
$(printf '%s\n' "${WORKBENCH_WORKSPACES_EXTRA_DIRS}" | command tr ':' '\n')
EOF
}

# _devtools_ws_filter <records> [<context> [<provider> [<name>]]]
# Keeps the records whose fields match, ignoring case. An empty argument
# matches anything; "-" as the provider means "no provider" (the
# Context-level workspaces directory). One awk process, not one tr per
# record, so a long list stays quick. ENVIRON, not -v, so a backslash in
# an argument isn't treated as an escape.
_devtools_ws_filter() {
    printf '%s\n' "$1" | WS_C="${2:-}" WS_P="${3:-}" WS_N="${4:-}" \
        command awk -F "${_DEVTOOLS_WS_SEP}" '
            $0 == "" { next }
            ENVIRON["WS_C"] != "" && tolower($2) != tolower(ENVIRON["WS_C"]) { next }
            ENVIRON["WS_P"] == "-" && $3 != "" { next }
            ENVIRON["WS_P"] != "" && ENVIRON["WS_P"] != "-" && tolower($3) != tolower(ENVIRON["WS_P"]) { next }
            ENVIRON["WS_N"] != "" && tolower($4) != tolower(ENVIRON["WS_N"]) { next }
            { print }
        '
}

# _devtools_ws_count <records> — the number of non-empty lines.
_devtools_ws_count() {
    printf '%s\n' "$1" | command grep -c . | command tr -d ' '
}

# _devtools_ws_where <group> <context> <provider> <path> — the location
# column: Context/Provider, Context, "(shared)" or the extra directory.
_devtools_ws_where() {
    local dir
    case "$1" in
        0) printf '(shared)' ;;
        1)
            if [[ -n "$3" ]]; then
                printf '%s/%s' "$2" "$3"
            else
                printf '%s' "$2"
            fi
            ;;
        *)
            dir="$(command dirname "$4")"
            # shellcheck disable=SC2088  # a display string, not a path
            case "${dir}" in
                "${HOME}"/*) dir="~/${dir#"${HOME}"/}" ;;
            esac
            printf '%s' "${dir}"
            ;;
    esac
}

# _devtools_ws_print_menu <records> — the numbered list, to stdout.
_devtools_ws_print_menu() {
    local n=0 group ctx prov name ws_path
    while IFS="${_DEVTOOLS_WS_SEP}" read -r group ctx prov name ws_path; do
        [[ -n "${ws_path}" ]] || continue
        n=$((n + 1))
        printf '  %2d) %-28s %s\n' "${n}" "$(_devtools_ws_where "${group}" "${ctx}" "${prov}" "${ws_path}")" "${name}"
    done <<EOF
$1
EOF
}

# _devtools_ws_have_tty — a person can be asked: /dev/tty opens. The same
# test as core's _wb_have_tty, kept here because that helper isn't part of
# the Core API contract (contracts/core-api.md).
_devtools_ws_have_tty() {
    { : </dev/tty; } 2>/dev/null
}

# _devtools_ws_pick_read <prompt> — one answer read from the terminal.
# Returns 1 at end of input. A separate function so tests can replace it.
_devtools_ws_pick_read() {
    local answer
    printf '%s' "$1" >/dev/tty
    if ! IFS= read -r answer </dev/tty; then
        echo >/dev/tty
        return 1
    fi
    printf '%s\n' "${answer}"
}

# _devtools_ws_editor — prints the command workspaces open with, and returns
# 1 when it isn't installed.
#
# WORKBENCH_WORKSPACE_EDITOR names it: code, code-insiders, or another
# editor that opens a *.code-workspace file given as its only argument
# (codium, cursor). Unset, stable code comes first and code-insiders is
# used only when code isn't installed, so installing Insiders to try it
# doesn't change which one opens (D142 follow-up). A value that isn't a
# plain command name is refused rather than run: it would be word-split
# differently in bash and zsh.
_devtools_ws_editor() {
    local e
    if [[ -n "${WORKBENCH_WORKSPACE_EDITOR:-}" ]]; then
        case "${WORKBENCH_WORKSPACE_EDITOR}" in
            *[[:space:]]*|-*) return 1 ;;
        esac
        command -v "${WORKBENCH_WORKSPACE_EDITOR}" >/dev/null 2>&1 || return 1
        printf '%s\n' "${WORKBENCH_WORKSPACE_EDITOR}"
        return 0
    fi
    for e in code code-insiders; do
        if command -v "${e}" >/dev/null 2>&1; then
            printf '%s\n' "${e}"
            return 0
        fi
    done
    return 1
}

# _devtools_ws_editor_error — says why _devtools_ws_editor failed.
_devtools_ws_editor_error() {
    if [[ -z "${WORKBENCH_WORKSPACE_EDITOR:-}" ]]; then
        log_error "open-workspace: Visual Studio Code is not installed (code or code-insiders)"
        return 0
    fi
    case "${WORKBENCH_WORKSPACE_EDITOR}" in
        *[[:space:]]*|-*)
            log_error "open-workspace: WORKBENCH_WORKSPACE_EDITOR must be a command name such as code-insiders, not '${WORKBENCH_WORKSPACE_EDITOR}'"
            ;;
        *)
            log_error "open-workspace: WORKBENCH_WORKSPACE_EDITOR is '${WORKBENCH_WORKSPACE_EDITOR}', which isn't installed — install it, or change or remove it in ~/.config/workbench/local/settings.sh ('wb settings edit')"
            ;;
    esac
}

# _devtools_ws_open <record> — says what it is opening, and in which editor,
# then opens it. Returns 1, with the reason, when the editor has gone. It
# always says so: VS Code gives no sign of its own when the workspace is
# already open in a window (it only focuses that window), or when the window
# opens on another desktop.
_devtools_ws_open() {
    local group ctx prov name ws_path editor shown
    IFS="${_DEVTOOLS_WS_SEP}" read -r group ctx prov name ws_path <<EOF
$1
EOF
    editor="$(_devtools_ws_editor)" || {
        _devtools_ws_editor_error
        return 1
    }
    shown="${ws_path}"
    # shellcheck disable=SC2088  # a display string, not a path
    case "${shown}" in
        "${HOME}"/*) shown="~/${shown#"${HOME}"/}" ;;
    esac
    echo "Opening ${name} ($(_devtools_ws_where "${group}" "${ctx}" "${prov}" "${ws_path}")) in ${editor}: ${shown}"
    command "${editor}" "${ws_path}"
}

_devtools_ws_usage() {
    command cat <<'EOF'
Usage: open-workspace
       open-workspace <context>
       open-workspace <name>
       open-workspace <context> <provider>
       open-workspace <context> <name>
       open-workspace <context> <provider> <name>

Opens a VS Code *.code-workspace file. With no arguments, lists every
workspace and asks which to open. Arguments narrow the list; when only one
workspace is left, it opens without asking. Matching ignores case.

A single word is a Context if one has that name, otherwise a workspace name.
After a Context, a word is a Provider if that Context has one with that name,
otherwise a workspace name.

Searched, under your projects base (workbench-git's projects_base, or
~/Projects):
  <base>/workspaces/                       shared by every Context
  <base>/<Context>/workspaces/
  <base>/<Context>/<Provider>/workspaces/
and each directory in WORKBENCH_WORKSPACES_EXTRA_DIRS (colon-separated, set
it in ~/.config/workbench/local/settings.sh).

Opens with code, or code-insiders when code isn't installed. To choose,
set WORKBENCH_WORKSPACE_EDITOR in settings.sh (code-insiders, codium, ...),
or for one call: WORKBENCH_WORKSPACE_EDITOR=code-insiders open-workspace <name>
EOF
}

open-workspace() {
    local records matches count answer what
    case "${1:-}" in
        -h|--help)
            _devtools_ws_usage
            return 0
            ;;
        -*)
            log_error "open-workspace: unknown option '$1' — see 'open-workspace --help'"
            return 2
            ;;
    esac
    if [[ $# -gt 3 ]]; then
        log_error "open-workspace: at most <context> <provider> <name> — see 'open-workspace --help'"
        return 2
    fi
    if ! _open-workspace-available; then
        _devtools_ws_editor_error
        return 1
    fi

    records="$(_devtools_ws_records)"
    if [[ -z "${records}" ]]; then
        log_error "open-workspace: no *.code-workspace files found under $(_devtools_ws_base) — see 'open-workspace --help' for where they go"
        return 1
    fi

    case $# in
        0)
            matches="${records}"
            what="workspaces"
            ;;
        1)
            # A Context wins over a workspace of the same name: the
            # Context's list still holds that workspace.
            matches="$(_devtools_ws_filter "${records}" "$1")"
            what="workspaces in $1"
            if [[ -z "${matches}" ]]; then
                matches="$(_devtools_ws_filter "${records}" "" "" "$1")"
                what="workspaces named $1"
            fi
            if [[ -z "${matches}" ]]; then
                log_error "open-workspace: no Context or workspace named '$1'"
                return 1
            fi
            ;;
        2)
            matches="$(_devtools_ws_filter "${records}" "$1")"
            if [[ -z "${matches}" ]]; then
                log_error "open-workspace: no Context named '$1'"
                return 1
            fi
            if [[ -n "$(_devtools_ws_filter "${matches}" "" "$2")" ]]; then
                matches="$(_devtools_ws_filter "${matches}" "" "$2")"
                what="workspaces in $1/$2"
            else
                matches="$(_devtools_ws_filter "${matches}" "" "" "$2")"
                what="workspaces named $2 in $1"
                if [[ -z "${matches}" ]]; then
                    log_error "open-workspace: '$1' has no Provider or workspace named '$2'"
                    return 1
                fi
            fi
            ;;
        3)
            matches="$(_devtools_ws_filter "${records}" "$1" "$2" "$3")"
            what="workspaces named $3 in $1/$2"
            if [[ -z "${matches}" ]]; then
                log_error "open-workspace: no workspace '$3' in $1/$2"
                return 1
            fi
            ;;
    esac

    count="$(_devtools_ws_count "${matches}")"
    # Arguments that narrow the list to one workspace open it. With no
    # arguments the list is always shown, even when it has one entry: a bare
    # open-workspace asks to see what's there (D142).
    if [[ "${count}" -eq 1 && $# -gt 0 ]]; then
        _devtools_ws_open "${matches}"
        return $?
    fi

    # "1 workspace in Personal:", "3 workspaces in Personal:".
    [[ "${count}" -eq 1 ]] && what="workspace${what#workspaces}"

    if ! _devtools_ws_have_tty; then
        echo "${count} ${what}:"
        _devtools_ws_print_menu "${matches}"
        log_error "open-workspace: no terminal to ask which — name one, for example: open-workspace <context> <name>"
        return 1
    fi

    echo "${count} ${what}:"
    _devtools_ws_print_menu "${matches}"
    echo
    answer="$(_devtools_ws_pick_read "Open which? [1-${count}, Enter to cancel]: ")" || return 0
    case "${answer}" in
        "")
            return 0
            ;;
        *[!0123456789]*)
            log_error "open-workspace: '${answer}' isn't a number from the list"
            return 2
            ;;
    esac
    # 10#: '08' would otherwise be read as a bad octal number.
    answer=$((10#${answer}))
    if [[ "${answer}" -lt 1 || "${answer}" -gt "${count}" ]]; then
        log_error "open-workspace: ${answer} isn't on the list (1-${count})"
        return 2
    fi
    _devtools_ws_open "$(printf '%s\n' "${matches}" | command sed -n "${answer}p")"
}

# _devtools_ws_complete <index> <command> <words...> — tab completion
# (workbench_complete, workbench-core D132). Word 1: Contexts and workspace
# names. Word 2, after a Context: its Providers and workspace names. Word 3,
# after a Context and Provider: their workspace names. Runs find, sort and
# awk only.
_devtools_ws_complete() {
    local idx="$1" records c="" p="" cur="" i=0 w
    shift 2
    for w in "$@"; do
        i=$((i + 1))
        case "${i}" in
            1) c="${w}" ;;
            2) p="${w}" ;;
        esac
        [[ "${i}" -eq "${idx}" ]] && cur="${w}"
    done
    case "${cur}" in
        -*)
            [[ "${idx}" -eq 1 ]] && printf '%s\n' --help
            return 0
            ;;
    esac
    records="$(_devtools_ws_records)"
    [[ -n "${records}" ]] || return 0
    case "${idx}" in
        1)
            printf '%s\n' "${records}" | command awk -F "${_DEVTOOLS_WS_SEP}" '
                $2 != "" && !seen["c" tolower($2)]++ { print $2 "\tcontext" }
                $4 != "" && !seen["n" tolower($4)]++ {
                    where = ($2 == "" ? "workspace" : ($3 == "" ? $2 : $2 "/" $3))
                    print $4 "\t" where
                }'
            ;;
        2)
            _devtools_ws_filter "${records}" "${c}" | command awk -F "${_DEVTOOLS_WS_SEP}" '
                $3 != "" && !seen["p" tolower($3)]++ { print $3 "\tprovider" }
                !seen["n" tolower($4)]++ { print $4 "\t" ($3 == "" ? $2 : $2 "/" $3) }'
            ;;
        3)
            _devtools_ws_filter "${records}" "${c}" "${p}" | command awk -F "${_DEVTOOLS_WS_SEP}" '
                !seen[tolower($4)]++ { print $4 }'
            ;;
    esac
}

# Only when the Core API has workbench_complete (1.13): an older core still
# sources this file from an earlier register list, and the command works
# there without completion rather than every shell start printing
# "command not found" (the guard D132 asks for).
if command -v workbench_complete >/dev/null 2>&1; then
    workbench_complete _devtools_ws_complete open-workspace
fi
