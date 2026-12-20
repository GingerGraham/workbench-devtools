#!/usr/bin/env bash
# tests/check-mise-shell.sh — workbench-devtools
# Plain bash, numbered OK:/FAIL: checks, matching workbench-core's
# tests/check-*.sh convention (no framework). Sources shell/mise.sh against a
# stub `mise` that logs its arguments: nothing is installed or run for real.
# Test snippets are single-quoted on purpose: the inner shell expands them.
# shellcheck disable=SC2016
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/devtools-mise-shell.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT
CALLS="${WORK}/calls.log"

# A PATH of the host's tools without any mise, and a second directory that
# holds the stub.
SANDBOX_BIN="${WORK}/bin"
STUB_BIN="${WORK}/stub"
mkdir -p "${SANDBOX_BIN}" "${STUB_BIN}"
for _tool in /usr/bin/* /bin/*; do
    _name="$(basename "${_tool}")"
    case "${_name}" in mise) continue ;; esac
    [[ -e "${SANDBOX_BIN}/${_name}" ]] || ln -s "${_tool}" "${SANDBOX_BIN}/${_name}"
done
unset _tool _name
cat > "${STUB_BIN}/mise" <<'STUB'
#!/bin/sh
echo "mise $*" >> "${CALLS}"
case "$*" in
    *--shims*) echo 'export WB_TEST_MISE_ACTIVATED=shims' ;;
    *)         echo 'export WB_TEST_MISE_ACTIVATED=full' ;;
esac
STUB
chmod 0755 "${STUB_BIN}/mise"

# _source_in <shell> <path-prefix-or-empty> <snippet-before> [<env assignments>...]
# Sources shell/mise.sh in a fresh <shell>, after <snippet-before>, and prints
# what the snippet after it reports. The calls the stub saw land in ${CALLS}.
# The shell is non-interactive (-c) unless WB_TEST_INTERACTIVE=1 is among the
# assignments, which adds -i.
_source_in() {
    local sh="$1" prefix="$2" before="$3" interactive_flag=""
    shift 3
    case " $* " in *" WB_TEST_INTERACTIVE=1 "*) interactive_flag="-i" ;; esac
    : > "${CALLS}"
    env -i PATH="${prefix}${SANDBOX_BIN}" HOME="${WORK}/home" CALLS="${CALLS}" \
        MISE_SH="${REPO_ROOT}/shell/mise.sh" BEFORE="${before}" "$@" \
        "${sh}" ${interactive_flag} -c '
            log_debug() { echo "[DEBUG] $*"; }
            log_warn()  { echo "[WARN] $*"; }
            eval "${BEFORE}"
            source "${MISE_SH}"
            echo "activated=${WB_TEST_MISE_ACTIVATED:-none}"
            leftovers="$(compgen -v 2>/dev/null | grep "^_wb_mise_" || true)"
            [ -z "${ZSH_VERSION:-}" ] && echo "leftovers=${leftovers}"
            true
        ' 2>&1
}

mkdir -p "${WORK}/home"

# ── Checks, run once per shell that is installed ──

for sh in bash zsh; do
    if ! command -v "${sh}" &>/dev/null; then
        ok "skipped: ${sh} not available"
        continue
    fi

    out="$(_source_in "${sh}" "" '' WORKBENCH_SHELL="${sh}")"
    if [[ ! -s "${CALLS}" ]] && grep -q 'activated=none' <<<"${out}" && grep -q 'mise: not installed' <<<"${out}"; then
        ok "${sh}: no mise on PATH: the stub is never called and nothing is activated"
    else
        fail "${sh}: no mise on PATH: calls '$(tr '\n' ';' < "${CALLS}")' output: ${out}"
    fi

    out="$(_source_in "${sh}" "${STUB_BIN}:" '' WORKBENCH_SHELL="${sh}")"
    if [[ "$(command cat "${CALLS}")" == "mise activate ${sh} --shims" ]] && grep -q 'activated=shims' <<<"${out}"; then
        ok "${sh}: default: mise activate ${sh} --shims, called once"
    else
        fail "${sh}: default: calls '$(tr '\n' ';' < "${CALLS}")' output: ${out}"
    fi

    _source_in "${sh}" "${STUB_BIN}:" '' WORKBENCH_SHELL="${sh}" WORKBENCH_MISE_ACTIVATE=full WB_TEST_INTERACTIVE=1 >/dev/null
    if [[ "$(command cat "${CALLS}")" == "mise activate ${sh}" ]]; then
        ok "${sh}: interactive, WORKBENCH_MISE_ACTIVATE=full: mise activate ${sh}, no --shims"
    else
        fail "${sh}: full: calls '$(tr '\n' ';' < "${CALLS}")'"
    fi

    out="$(_source_in "${sh}" "${STUB_BIN}:" '' WORKBENCH_SHELL="${sh}" WORKBENCH_MISE_ACTIVATE=full)"
    if [[ "$(command cat "${CALLS}")" == "mise activate ${sh} --shims" ]] && grep -q 'not an interactive shell' <<<"${out}"; then
        ok "${sh}: non-interactive, WORKBENCH_MISE_ACTIVATE=full: shims instead, and says so"
    else
        fail "${sh}: non-interactive full: calls '$(tr '\n' ';' < "${CALLS}")' output: ${out}"
    fi

    _source_in "${sh}" "${STUB_BIN}:" '' WORKBENCH_SHELL="${sh}" WB_TEST_INTERACTIVE=1 >/dev/null
    if [[ "$(command cat "${CALLS}")" == "mise activate ${sh} --shims" ]]; then
        ok "${sh}: interactive, default: shims"
    else
        fail "${sh}: interactive default: calls '$(tr '\n' ';' < "${CALLS}")'"
    fi

    _source_in "${sh}" "${STUB_BIN}:" '' WORKBENCH_SHELL="${sh}" WORKBENCH_MISE_ACTIVATE=off >/dev/null
    if [[ ! -s "${CALLS}" ]]; then
        ok "${sh}: WORKBENCH_MISE_ACTIVATE=off: the stub is not called"
    else
        fail "${sh}: off: calls '$(tr '\n' ';' < "${CALLS}")'"
    fi

    out="$(_source_in "${sh}" "${STUB_BIN}:" '' WORKBENCH_SHELL="${sh}" WORKBENCH_MISE_ACTIVATE=nonsense)"
    if [[ "$(command cat "${CALLS}")" == "mise activate ${sh} --shims" ]] && grep -q "\[WARN\] mise: WORKBENCH_MISE_ACTIVATE='nonsense'" <<<"${out}"; then
        ok "${sh}: an unknown WORKBENCH_MISE_ACTIVATE warns and uses shims"
    else
        fail "${sh}: nonsense: calls '$(tr '\n' ';' < "${CALLS}")' output: ${out}"
    fi

    _source_in "${sh}" "${STUB_BIN}:" '_mise_hook() { :; }' WORKBENCH_SHELL="${sh}" >/dev/null
    if [[ ! -s "${CALLS}" ]]; then
        ok "${sh}: _mise_hook already defined: the stub is not called"
    else
        fail "${sh}: _mise_hook defined: calls '$(tr '\n' ';' < "${CALLS}")'"
    fi
done

# ── bash only: no _wb_mise_* variable survives the file ──

out="$(_source_in bash "${STUB_BIN}:" '' WORKBENCH_SHELL=bash)"
if grep -q '^leftovers=$' <<<"${out}"; then
    ok "bash: no _wb_mise_* variables left set after sourcing"
else
    fail "bash: variables left behind: ${out}"
fi

echo
echo "==============================="
echo "Total OK/FAIL checks: ${check_no}, failed: ${FAILED}"
echo "==============================="
[[ "${FAILED}" -eq 0 ]]
