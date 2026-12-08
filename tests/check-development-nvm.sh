#!/usr/bin/env bash
# tests/check-development-nvm.sh — workbench-devtools
# Plain bash, numbered OK:/FAIL: checks, matching workbench-core's
# tests/check-*.sh convention (no framework). shell/development.sh defines
# lazy-load stubs for nvm/node/npm/npx; it must not do so when nvm is
# already active in the shell (a real `nvm` function, or a non-empty
# NVM_BIN), and it must behave the same under zsh. Every case runs in
# `env -i` with a fake HOME and a fake nvm.sh: nothing real is touched.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
DEV_SH="${REPO_ROOT}/shell/development.sh"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/devtools-nvm.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

HOME_DIR="${WORK}/home"
mkdir -p "${HOME_DIR}/.nvm"
# A fake nvm.sh that does nothing but must be non-empty (the guard is -s).
echo '# fake nvm.sh' > "${HOME_DIR}/.nvm/nvm.sh"

# _probe <shell> <setup-snippet> <repeat-count>
# Runs <setup-snippet>, sources development.sh <repeat-count> times, then
# prints one line:
#   stubs=<n> nvm_sum=<cksum of declare -f nvm> var=<yes|no>
# stubs is how many of nvm/node/npm/npx are functions, nvm_sum identifies
# the nvm function's body, and var says whether a variable named nvm exists.
_probe() {
    local sh="$1" setup="$2" repeat="${3:-1}"
    # shellcheck disable=SC2016 # expanded by the inner shell, not here
    env -i PATH="${PATH}" HOME="${HOME_DIR}" SETUP="${setup}" DEV_SH="${DEV_SH}" REPEAT="${repeat}" \
        "${sh}" -c '
            log_debug() { :; }
            eval "${SETUP}"
            i=0
            while [ "${i}" -lt "${REPEAT}" ]; do
                . "${DEV_SH}" >/dev/null 2>&1
                i=$((i + 1))
            done
            n=0
            for f in nvm node npm npx; do
                declare -f "${f}" >/dev/null 2>&1 && n=$((n + 1))
            done
            sum="$(declare -f nvm 2>/dev/null | cksum)"
            if typeset -p nvm >/dev/null 2>&1; then v=yes; else v=no; fi
            echo "stubs=${n} nvm_sum=${sum% *} var=${v}"
        ' 2>&1
}

# The body of a real nvm function, as a user's rc would have defined it.
REAL_NVM='nvm() { echo "real nvm"; }'
# What `declare -f nvm` reports for it, per shell, measured before sourcing.
_before_sum() {
    local sh="$1"
    # shellcheck disable=SC2016 # expanded by the inner shell, not here
    env -i PATH="${PATH}" HOME="${HOME_DIR}" REAL="${REAL_NVM}" "${sh}" -c \
        'eval "${REAL}"; sum="$(declare -f nvm | cksum)"; echo "${sum% *}"' 2>&1
}

_field() { # _field <line> <name>
    printf '%s\n' "$1" | tr ' ' '\n' | sed -n "s/^$2=//p"
}

for sh in bash zsh; do
    if ! command -v "${sh}" >/dev/null 2>&1; then
        echo "SKIP: ${sh} not installed -- development.sh nvm checks"
        continue
    fi

    # 1. Plain host: nvm.sh present, no nvm function, no NVM_BIN -> stubs.
    out="$(_probe "${sh}" ':' 1)"
    if [[ "$(_field "${out}" stubs)" == "4" ]]; then
        ok "${sh}: nvm.sh present, nvm not loaded: nvm/node/npm/npx stubs are defined"
    else
        fail "${sh}: expected 4 stubs on a plain host, got: ${out}"
    fi
    if [[ "$(_field "${out}" var)" == "no" ]]; then
        ok "${sh}: no variable named nvm exists after sourcing (plain host)"
    else
        fail "${sh}: a variable named nvm exists after sourcing (plain host): ${out}"
    fi

    # 2. A real nvm() already defined -> no stubs, same function afterwards.
    before="$(_before_sum "${sh}")"
    out="$(_probe "${sh}" "${REAL_NVM}" 1)"
    if [[ "$(_field "${out}" stubs)" == "1" && "$(_field "${out}" nvm_sum)" == "${before}" ]]; then
        ok "${sh}: a loaded nvm function is left alone (no node/npm/npx stubs, nvm unchanged)"
    else
        fail "${sh}: loaded nvm function was replaced or stubs were added (before sum ${before}): ${out}"
    fi
    if [[ "$(_field "${out}" var)" == "no" ]]; then
        ok "${sh}: no variable named nvm exists after sourcing (nvm function loaded)"
    else
        fail "${sh}: a variable named nvm exists after sourcing (nvm function loaded): ${out}"
    fi

    # 3. NVM_BIN set, no nvm function -> no stubs.
    out="$(_probe "${sh}" 'export NVM_BIN=/somewhere/node/bin' 1)"
    if [[ "$(_field "${out}" stubs)" == "0" ]]; then
        ok "${sh}: NVM_BIN set, no nvm function: no stubs are defined"
    else
        fail "${sh}: NVM_BIN is set but stubs were defined: ${out}"
    fi
    if [[ "$(_field "${out}" var)" == "no" ]]; then
        ok "${sh}: no variable named nvm exists after sourcing (NVM_BIN set)"
    else
        fail "${sh}: a variable named nvm exists after sourcing (NVM_BIN set): ${out}"
    fi

    # An empty NVM_BIN does not count as "nvm is loaded".
    out="$(_probe "${sh}" 'export NVM_BIN=' 1)"
    if [[ "$(_field "${out}" stubs)" == "4" ]]; then
        ok "${sh}: an empty NVM_BIN still gets the stubs"
    else
        fail "${sh}: empty NVM_BIN suppressed the stubs: ${out}"
    fi

    # 4. Sourcing twice gives the same result as sourcing once.
    for case_setup in ':' "${REAL_NVM}" 'export NVM_BIN=/somewhere/node/bin'; do
        once="$(_probe "${sh}" "${case_setup}" 1)"
        twice="$(_probe "${sh}" "${case_setup}" 2)"
        if [[ "${once}" == "${twice}" ]]; then
            ok "${sh}: sourcing twice changes nothing (setup: ${case_setup})"
        else
            fail "${sh}: second source changed the result (setup: ${case_setup}): once='${once}' twice='${twice}'"
        fi
    done
done

# ── Default Node's bin directory on PATH (workbench-core D147) ───────────────
# Tools installed with `npm install -g` live in the default Node's bin
# directory. The stubs must put it on PATH without loading nvm.sh.

# _make_nvm_fixture <nvm-dir>
# Four installed versions, the lts/* -> lts/jod -> v22.20.0 alias chain, and
# a fake `bw` in v22.20.0/bin. alias/default is left for each case to write.
_make_nvm_fixture() {
    local dir="$1" v
    rm -rf "${dir}"
    for v in v20.18.0 v22.9.0 v22.20.0 v24.1.0; do
        mkdir -p "${dir}/versions/node/${v}/bin"
    done
    mkdir -p "${dir}/alias/lts"
    echo '# fake nvm.sh' > "${dir}/nvm.sh"
    echo 'lts/jod' > "${dir}/alias/lts/*"
    echo 'v22.20.0' > "${dir}/alias/lts/jod"
    printf '#!/bin/sh\necho fake bw\n' > "${dir}/versions/node/v22.20.0/bin/bw"
    chmod +x "${dir}/versions/node/v22.20.0/bin/bw"
}

# _path_probe <shell> <nvm-dir> <setup-snippet> <repeat-count>
# Sources development.sh <repeat-count> times under <shell> with NVM_DIR set,
# then prints three lines: PATH=<path>, BW=<command -v bw>, HELPER=<yes|no>.
_path_probe() {
    local sh="$1" nvm_dir="$2" setup="$3" repeat="${4:-1}"
    # shellcheck disable=SC2016 # expanded by the inner shell, not here
    env -i PATH="${PATH}" HOME="${HOME_DIR}" NVM_DIR="${nvm_dir}" SETUP="${setup}" DEV_SH="${DEV_SH}" REPEAT="${repeat}" \
        "${sh}" -c '
            log_debug() { :; }
            eval "${SETUP}"
            i=0
            while [ "${i}" -lt "${REPEAT}" ]; do
                . "${DEV_SH}" >/dev/null 2>&1
                i=$((i + 1))
            done
            echo "PATH=${PATH}"
            echo "BW=$(command -v bw 2>/dev/null)"
            if declare -f _wb_nvm_default_bin >/dev/null 2>&1; then echo "HELPER=yes"; else echo "HELPER=no"; fi
        ' 2>&1
}

_line() { # _line <output> <name>  -> the value of the NAME=value line
    printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -n 1
}

NVM_FIX="${WORK}/nvm-fixture"
VERSIONS="${NVM_FIX}/versions/node"

for sh in bash zsh; do
    if ! command -v "${sh}" >/dev/null 2>&1; then
        echo "SKIP: ${sh} not installed -- development.sh default-Node PATH checks"
        continue
    fi

    # The PATH this shell ends up with when nvm has no default alias: what
    # every "PATH unchanged" case below is compared with. (development.sh
    # may add other entries of its own on a host that has Go installed.)
    _make_nvm_fixture "${NVM_FIX}"
    baseline="$(_line "$(_path_probe "${sh}" "${NVM_FIX}" ':' 1)" PATH)"

    # _expect_first <label> <alias/default content> <expected bin dir>
    _expect_first() {
        local label="$1" content="$2" want="$3" out got
        _make_nvm_fixture "${NVM_FIX}"
        printf '%s\n' "${content}" > "${NVM_FIX}/alias/default"
        out="$(_path_probe "${sh}" "${NVM_FIX}" ':' 1)"
        got="$(_line "${out}" PATH)"
        if [[ "${got%%:*}" == "${want}" ]]; then
            ok "${sh}: default '${content}' puts ${want#"${VERSIONS}/"} first on PATH (${label})"
        else
            fail "${sh}: default '${content}' (${label}): first PATH entry '${got%%:*}', wanted '${want}'"
        fi
    }

    # _expect_unchanged <label> <alias/default content, or NONE for no file>
    _expect_unchanged() {
        local label="$1" content="$2" out got
        _make_nvm_fixture "${NVM_FIX}"
        [[ "${content}" == "NONE" ]] || printf '%s\n' "${content}" > "${NVM_FIX}/alias/default"
        out="$(_path_probe "${sh}" "${NVM_FIX}" ':' 1)"
        got="$(_line "${out}" PATH)"
        if [[ "${got}" == "${baseline}" ]]; then
            ok "${sh}: PATH is unchanged for ${label}"
        else
            fail "${sh}: PATH changed for ${label}: '${got}' (baseline '${baseline}')"
        fi
    }

    # 1. lts/* -> lts/jod -> v22.20.0: first on PATH, and bw is found.
    _make_nvm_fixture "${NVM_FIX}"
    echo 'lts/*' > "${NVM_FIX}/alias/default"
    out="$(_path_probe "${sh}" "${NVM_FIX}" ':' 1)"
    got="$(_line "${out}" PATH)"
    if [[ "${got%%:*}" == "${VERSIONS}/v22.20.0/bin" ]]; then
        ok "${sh}: default lts/* follows the alias chain to v22.20.0 and puts its bin first on PATH"
    else
        fail "${sh}: default lts/*: first PATH entry '${got%%:*}'"
    fi
    if [[ "$(_line "${out}" BW)" == "${VERSIONS}/v22.20.0/bin/bw" ]]; then
        ok "${sh}: bw (installed with npm install -g) is found before nvm loads"
    else
        fail "${sh}: bw not found on PATH: '$(_line "${out}" BW)'"
    fi

    # 2. A partial version picks the highest match numerically (22.20 > 22.9).
    _expect_first "numeric sort, not lexical" "22" "${VERSIONS}/v22.20.0/bin"
    # 3. An exact version, with and without the leading v.
    _expect_first "exact" "v20.18.0" "${VERSIONS}/v20.18.0/bin"
    _expect_first "exact, no leading v" "20.18.0" "${VERSIONS}/v20.18.0/bin"
    # 4. node / stable: the highest installed.
    _expect_first "highest installed" "node" "${VERSIONS}/v24.1.0/bin"
    _expect_first "highest installed" "stable" "${VERSIONS}/v24.1.0/bin"

    # 5. Nothing to add: system, not installed, a missing alias, an empty
    #    file, no file at all.
    _expect_unchanged "default 'system'" "system"
    _expect_unchanged "default '21' (not installed)" "21"
    _expect_unchanged "default 'lts/missing'" "lts/missing"
    _expect_unchanged "an empty alias/default" ""
    _expect_unchanged "no alias/default file" "NONE"

    # 6. An alias loop ends, and PATH is unchanged.
    _make_nvm_fixture "${NVM_FIX}"
    echo a > "${NVM_FIX}/alias/default"
    echo b > "${NVM_FIX}/alias/a"
    echo a > "${NVM_FIX}/alias/b"
    out="$(_path_probe "${sh}" "${NVM_FIX}" ':' 1)"
    if [[ "$(_line "${out}" PATH)" == "${baseline}" ]]; then
        ok "${sh}: an alias loop ends and leaves PATH unchanged"
    else
        fail "${sh}: alias loop: $(_line "${out}" PATH)"
    fi

    # 7. Sourced twice: the entry appears once.
    _make_nvm_fixture "${NVM_FIX}"
    echo 'lts/*' > "${NVM_FIX}/alias/default"
    out="$(_path_probe "${sh}" "${NVM_FIX}" ':' 2)"
    count="$(_line "${out}" PATH | tr ':' '\n' | grep -c -F "${VERSIONS}/v22.20.0/bin")"
    if [[ "${count}" == "1" ]]; then
        ok "${sh}: sourced twice, the default Node's bin directory is on PATH once"
    else
        fail "${sh}: sourced twice, the directory appears ${count} times"
    fi

    # 8. nvm already loaded (a real nvm function, or NVM_BIN): PATH unchanged.
    for loaded in "${REAL_NVM}" 'export NVM_BIN=/somewhere/node/bin'; do
        out="$(_path_probe "${sh}" "${NVM_FIX}" "${loaded}" 1)"
        if [[ "$(_line "${out}" PATH)" != *"${VERSIONS}"* ]]; then
            ok "${sh}: nvm already loaded: the default Node's bin directory is not added (${loaded%%[ =]*})"
        else
            fail "${sh}: nvm already loaded, but PATH changed: $(_line "${out}" PATH)"
        fi
    done

    # 9. The helper does not outlive development.sh.
    if [[ "$(_line "${out}" HELPER)" == "no" ]] \
        && [[ "$(_line "$(_path_probe "${sh}" "${NVM_FIX}" ':' 1)" HELPER)" == "no" ]]; then
        ok "${sh}: _wb_nvm_default_bin is not defined after sourcing"
    else
        fail "${sh}: _wb_nvm_default_bin is still defined after sourcing"
    fi
done

echo
echo "==============================="
echo "Total OK/FAIL checks: ${check_no}, failed: ${FAILED}"
echo "==============================="
[[ "${FAILED}" -eq 0 ]]
