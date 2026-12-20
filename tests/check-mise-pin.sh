#!/usr/bin/env bash
# tests/check-mise-pin.sh — workbench-devtools
# Plain bash, numbered OK:/FAIL: checks, matching workbench-core's
# tests/check-*.sh convention (no framework). Sources shell/mise-pin.sh in a
# fresh shell with HOME and XDG_CONFIG_HOME in a temporary folder, and stubs
# curl, wb, workbench_pick, _read_prompt and the log functions. Every stub
# appends what it saw to ${CALLS}. No network, nothing installed.
# Test snippets are single-quoted on purpose: the inner shell expands them.
# shellcheck disable=SC2016
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/devtools-mise-pin.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT
CALLS="${WORK}/calls.log"
HOME_T="${WORK}/home"
OVERRIDES="${HOME_T}/.config/workbench/local/overrides/devtools.sh"
SETTINGS="${HOME_T}/.config/workbench/local/settings.sh"
INSTRUCTIONS="${HOME_T}/.local/lib/mise/mise-self-update-instructions.toml"
MARKER='# Managed by workbench-devtools (mise-pin). mise-unpin removes this file.'

# The host's tools, without any mise, brew or pacman.
SANDBOX_BIN="${WORK}/bin"
mkdir -p "${SANDBOX_BIN}"
for _tool in /usr/bin/* /bin/*; do
    _name="$(basename "${_tool}")"
    case "${_name}" in mise|brew|pacman) continue ;; esac
    [[ -e "${SANDBOX_BIN}/${_name}" ]] || ln -s "${_tool}" "${SANDBOX_BIN}/${_name}"
done
unset _tool _name

# read -d '' rather than $(cat <<EOF): bash 3.2 mis-parses a here-document with
# unbalanced parentheses (a case pattern) inside a command substitution.
IFS= read -r -d '' STUBS <<'EOF' || true
log_info()  { echo "[INFO] $*"; }
log_warn()  { echo "[WARN] $*"; }
log_error() { echo "[ERROR] $*"; }
log_debug() { :; }
# curl: CURL_MODE=ok answers 200 (and the fixture for a list), 404 fails with
# curl's HTTP-error status 22, rate answers 403, down fails to connect.
curl() {
    echo "curl $*" >> "${CALLS}"
    case "${CURL_MODE:-ok}" in
        404)  case "$*" in *http_code*) printf '404' ;; esac; return 22 ;;
        rate) case "$*" in *http_code*) printf '403' ;; esac; return 22 ;;
        down) return 6 ;;
    esac
    case "$*" in
        *http_code*)    printf '200' ;;
        *per_page=20*)  command cat "${FIXTURES}/mise-releases.json" ;;
    esac
}
wb() { echo "wb $* [WORKBENCH_MISE_VERSION=${WORKBENCH_MISE_VERSION:-}]" >> "${CALLS}"; return "${WB_RC:-0}"; }
workbench_pick() {
    echo "workbench_pick $*" >> "${CALLS}"
    command cat > "${WORK}/picker-input.txt"
    [ "${PICK_RC:-0}" -eq 0 ] && printf '%s\n' "${PICK_VALUE:-}"
    return "${PICK_RC:-0}"
}
_read_prompt() { echo "prompt $1" >> "${CALLS}"; eval "$2=\${PROMPT_ANSWER:-}"; }
EOF

# _pin <shell> <snippet> [VAR=value ...]
# Runs <snippet> in a fresh <shell> that has sourced shell/mise-pin.sh.
_pin() {
    local sh="$1" snippet="$2"
    shift 2
    : > "${CALLS}"
    env -i PATH="${SANDBOX_BIN}" HOME="${HOME_T}" XDG_CONFIG_HOME="${HOME_T}/.config" \
        CALLS="${CALLS}" WORK="${WORK}" FIXTURES="${REPO_ROOT}/tests/fixtures" \
        STUBS="${STUBS}" PIN_SH="${REPO_ROOT}/shell/mise-pin.sh" SNIPPET="${snippet}" "$@" \
        "${sh}" -c 'eval "${STUBS}"; source "${PIN_SH}"; eval "${SNIPPET}"' 2>&1
}

_fresh_home() {
    rm -rf "${HOME_T}"
    mkdir -p "${HOME_T}/.config/workbench/local/overrides" "${HOME_T}/.local/bin"
}

_pin_lines() { grep -c '^export WORKBENCH_MISE_VERSION=' "${OVERRIDES}" 2>/dev/null; }

_stub_mise() {
    printf '#!/bin/sh\necho "%s linux-x64 (2026-11-01)"\n' "$1" > "${HOME_T}/.local/bin/mise"
    chmod 0755 "${HOME_T}/.local/bin/mise"
}

# ── Checks that run in bash, and again in zsh when it is installed ──

run_core_checks() {
    local sh="$1" out

    _fresh_home
    out="$(_pin "${sh}" 'mise-pin "v2026.1; rm -rf x"; echo "rc=$?"')"
    if grep -q '^rc=2$' <<<"${out}" && grep -q "isn't a mise version" <<<"${out}" \
        && ! grep -q '^curl' "${CALLS}" && [[ ! -e "${OVERRIDES}" ]]; then
        ok "${sh}: a malformed version: return 2, no request, no file"
    else
        fail "${sh}: malformed version: ${out} calls: $(tr '\n' ';' < "${CALLS}")"
    fi

    _fresh_home
    out="$(_pin "${sh}" 'mise-pin 2026.12.0; echo "rc=$?"; echo "shell=${WORKBENCH_MISE_VERSION:-unset}"')"
    if grep -q '^rc=0$' <<<"${out}" \
        && [[ "$(_pin_lines)" == "1" ]] && grep -qx 'export WORKBENCH_MISE_VERSION="v2026.12.0"' "${OVERRIDES}" \
        && grep -q 'releases/tags/v2026.12.0 ' <<<"$(sed 's/$/ /' "${CALLS}")" \
        && grep -qF 'wb tools install mise [WORKBENCH_MISE_VERSION=v2026.12.0]' "${CALLS}" \
        && grep -q '^shell=v2026.12.0$' <<<"${out}"; then
        ok "${sh}: mise-pin 2026.12.0: checks the release, writes one line, installs with the pin set, exports it here"
    else
        fail "${sh}: mise-pin 2026.12.0: ${out} calls: $(tr '\n' ';' < "${CALLS}") file: $(command cat "${OVERRIDES}" 2>&1)"
    fi

    out="$(_pin "${sh}" 'mise-pin v2026.12.1; echo "rc=$?"')"
    if grep -q '^rc=0$' <<<"${out}" && [[ "$(_pin_lines)" == "1" ]] \
        && grep -qx 'export WORKBENCH_MISE_VERSION="v2026.12.1"' "${OVERRIDES}" \
        && ! grep -q '2026.12.0"' "${OVERRIDES}"; then
        ok "${sh}: pinning again replaces the line, it is not duplicated"
    else
        fail "${sh}: second pin: ${out} file: $(command cat "${OVERRIDES}" 2>&1)"
    fi

    # The earlier pin stays when the install fails.
    out="$(_pin "${sh}" 'mise-pin 2026.12.5; echo "rc=$?"; echo "shell=${WORKBENCH_MISE_VERSION:-unset}"' WB_RC=7)"
    if grep -q '^rc=7$' <<<"${out}" && grep -q 'install failed — pin left as it was' <<<"${out}" \
        && grep -qx 'export WORKBENCH_MISE_VERSION="v2026.12.1"' "${OVERRIDES}" && [[ "$(_pin_lines)" == "1" ]] \
        && grep -q '^shell=v2026.12.1$' <<<"${out}"; then
        ok "${sh}: a failed install puts the previous pin back, in the file and in this shell, and returns the install's status"
    else
        fail "${sh}: failed install over a pin: ${out} file: $(command cat "${OVERRIDES}" 2>&1)"
    fi
}

for sh in bash zsh; do
    if ! command -v "${sh}" &>/dev/null; then
        ok "skipped: ${sh} not available"
        continue
    fi
    run_core_checks "${sh}"

    # ── unpin ──
    _fresh_home
    _pin "${sh}" 'mise-pin 2026.12.0' >/dev/null
    mkdir -p "${HOME_T}/.local/lib/mise"
    printf '%s\nmessage = "x"\n' "${MARKER}" > "${INSTRUCTIONS}"
    _stub_mise 2026.11.4
    out="$(_pin "${sh}" 'mise-unpin; echo "rc=$?"; echo "shell=${WORKBENCH_MISE_VERSION:-unset}"')"
    if grep -q '^rc=0$' <<<"${out}" && [[ "$(_pin_lines)" == "0" ]] && grep -q '^shell=unset$' <<<"${out}" \
        && [[ ! -e "${INSTRUCTIONS}" && ! -d "${HOME_T}/.local/lib/mise" ]] \
        && grep -q 'mise unpinned. It stays at v2026.11.4' <<<"${out}" \
        && ! grep -q '^wb ' "${CALLS}"; then
        ok "${sh}: mise-unpin removes the line, the variable and workbench's instructions file, and installs nothing"
    else
        fail "${sh}: mise-unpin: ${out} file: $(command cat "${OVERRIDES}" 2>&1)"
    fi
done

# ── bash only from here ──

# 7. The template's commented example is left alone; the real line is appended.
_fresh_home
printf '# Pin mise to one release.\n# export WORKBENCH_MISE_VERSION="v2026.12.0"\n' > "${OVERRIDES}"
_pin bash 'mise-pin 2026.12.3' >/dev/null
if [[ "$(_pin_lines)" == "1" ]] && grep -qx '# export WORKBENCH_MISE_VERSION="v2026.12.0"' "${OVERRIDES}" \
    && grep -qx 'export WORKBENCH_MISE_VERSION="v2026.12.3"' "${OVERRIDES}"; then
    ok "a commented example in the overrides file stays as it is, and the real line is appended"
else
    fail "commented example: $(command cat "${OVERRIDES}")"
fi

# 4. A release GitHub does not have: nothing written, wb not called.
_fresh_home
out="$(_pin bash 'mise-pin 2099.1.1; echo "rc=$?"' CURL_MODE=404)"
if grep -q '^rc=1$' <<<"${out}" && grep -q 'no mise release v2099.1.1' <<<"${out}" \
    && [[ ! -e "${OVERRIDES}" ]] && ! grep -q '^wb ' "${CALLS}"; then
    ok "a version with no release (404): error, nothing written, wb not called"
else
    fail "404: ${out} calls: $(tr '\n' ';' < "${CALLS}")"
fi

out="$(_pin bash 'mise-pin 2026.12.0; echo "rc=$?"' CURL_MODE=rate)"
if grep -q '^rc=1$' <<<"${out}" && grep -q 'HTTP 403' <<<"${out}" && [[ ! -e "${OVERRIDES}" ]] && ! grep -q '^wb ' "${CALLS}"; then
    ok "GitHub refusing the request (HTTP 403): reported as such, nothing written"
else
    fail "403: ${out}"
fi

out="$(_pin bash 'mise-pin 2026.12.0; echo "rc=$?"' CURL_MODE=down)"
if grep -q '^rc=1$' <<<"${out}" && grep -q 'could not reach GitHub' <<<"${out}" && [[ ! -e "${OVERRIDES}" ]]; then
    ok "no network: error, nothing written"
else
    fail "network down: ${out}"
fi

# 5b. A failed install with no earlier pin leaves none.
_fresh_home
out="$(_pin bash 'mise-pin 2026.12.5; echo "rc=$?"; echo "shell=${WORKBENCH_MISE_VERSION:-unset}"' WB_RC=3)"
if grep -q '^rc=3$' <<<"${out}" && [[ "$(_pin_lines)" == "0" ]] && grep -q '^shell=unset$' <<<"${out}"; then
    ok "a failed install with no earlier pin: the line is removed again, and the variable unset"
else
    fail "failed install, no earlier pin: ${out} file: $(command cat "${OVERRIDES}" 2>&1)"
fi

# 6. settings.sh wins: refuse, name the file and line, write nothing.
_fresh_home
printf '# settings\nexport FOO=1\nWORKBENCH_MISE_VERSION=v2026.1.0\n' > "${SETTINGS}"
out="$(_pin bash 'mise-pin 2026.12.0; echo "rc=$?"; mise-unpin; echo "rc=$?"')"
if [[ "$(grep -c '^rc=1$' <<<"${out}")" == "2" ]] && grep -q 'settings.sh sets WORKBENCH_MISE_VERSION, which wins over mise-pin' <<<"${out}" \
    && grep -q 'settings.sh, line 3' <<<"${out}" && [[ ! -e "${OVERRIDES}" ]] && ! grep -q '^curl\|^wb ' "${CALLS}"; then
    ok "settings.sh setting WORKBENCH_MISE_VERSION: mise-pin and mise-unpin refuse, naming the line, writing nothing"
else
    fail "settings.sh wins: ${out}"
fi
printf '# WORKBENCH_MISE_VERSION=v2026.1.0\n' > "${SETTINGS}"
out="$(_pin bash 'mise-pin 2026.12.0; echo "rc=$?"')"
if grep -q '^rc=0$' <<<"${out}"; then
    ok "a commented line in settings.sh is not a setting"
else
    fail "commented settings.sh line: ${out}"
fi

# 8. Package-managed mise: refused with the switch.
_fresh_home
mkdir -p "${WORK}/brewbin"
printf '#!/bin/sh\necho 2026.1.0\n' > "${WORK}/brewbin/mise"; chmod 0755 "${WORK}/brewbin/mise"
out="$(_pin bash 'brew() { return 0; }; PATH="${WORK}/brewbin:${PATH}"; mise-pin 2026.12.0; echo "rc=$?"')"
if grep -q '^rc=1$' <<<"${out}" && grep -q 'brew uninstall mise' <<<"${out}" && [[ ! -e "${OVERRIDES}" ]] && ! grep -q '^curl\|^wb ' "${CALLS}"; then
    ok "a Homebrew-owned mise: mise-pin refuses with 'brew uninstall mise', writes nothing"
else
    fail "brew-owned mise: ${out}"
fi
out="$(_pin bash 'pacman() { [ "$1" = "-Qo" ]; }; PATH="${WORK}/brewbin:${PATH}"; mise-pin 2026.12.0; echo "rc=$?"')"
if grep -q '^rc=1$' <<<"${out}" && grep -q 'pacman -R mise' <<<"${out}"; then
    ok "a pacman-owned mise: mise-pin refuses with the pacman switch"
else
    fail "pacman-owned mise: ${out}"
fi
out="$(_pin bash 'PATH="${WORK}/brewbin:${PATH}"; mise-pin 2026.12.0; echo "rc=$?"')"
if grep -q '^rc=1$' <<<"${out}" && grep -q "was not installed by workbench" <<<"${out}"; then
    ok "a mise installed some other way: mise-pin refuses"
else
    fail "foreign mise: ${out}"
fi

# 9. No argument, no terminal: usage and the newest tags, return 2.
_fresh_home
out="$(_pin bash 'mise-pin; echo "rc=$?"' PICK_RC=3)"
if grep -q '^rc=2$' <<<"${out}" && grep -q '^Usage: mise-pin' <<<"${out}" && grep -q '^  v2026.12.14$' <<<"${out}" \
    && grep -q '^  v2026.12.9$' <<<"${out}" && [[ ! -e "${OVERRIDES}" ]]; then
    ok "mise-pin with no terminal for the picker: usage and recent releases printed, return 2, nothing written"
else
    fail "no terminal: ${out}"
fi

# 9b. With a terminal: rows go to workbench_pick, the choice is pinned; q cancels.
_fresh_home
_stub_mise 2026.12.13
printf '\nexport WORKBENCH_MISE_VERSION="v2026.12.9"\n' > "${OVERRIDES}"
out="$(_pin bash 'date() { if [[ "$*" == "-u +%s" ]]; then echo 1797724800; else command date "$@"; fi; }
mise-pin; echo "rc=$?"' PICK_VALUE=v2026.12.13)"
if grep -q '^rc=0$' <<<"${out}" && grep -qF 'workbench_pick --prompt Pin mise to' "${CALLS}" \
    && [[ "$(head -1 "${WORK}/picker-input.txt")" == "$(printf 'Release\tPublished\tNote')" ]] \
    && grep -q "^v2026.12.14	2026-12-19	under 24h old$" "${WORK}/picker-input.txt" \
    && grep -q "^v2026.12.13	2026-12-18	installed$" "${WORK}/picker-input.txt" \
    && grep -q "^v2026.12.9	2026-12-12	pinned$" "${WORK}/picker-input.txt" \
    && ! grep -q 'rc\|2026.12.16\|2026.12.15' "${WORK}/picker-input.txt" \
    && grep -qx 'export WORKBENCH_MISE_VERSION="v2026.12.13"' "${OVERRIDES}"; then
    ok "mise-pin with a terminal: stable releases listed with their notes, the picked one pinned"
else
    fail "picker: ${out} input: $(command cat "${WORK}/picker-input.txt" 2>&1)"
fi
out="$(_pin bash 'mise-pin; echo "rc=$?"' PICK_RC=1)"
if grep -q '^rc=1$' <<<"${out}" && grep -q 'No change' <<<"${out}" && grep -qx 'export WORKBENCH_MISE_VERSION="v2026.12.13"' "${OVERRIDES}" && ! grep -q '^wb ' "${CALLS}"; then
    ok "cancelling the picker: No change, the pin stays, nothing installed"
else
    fail "picker cancel: ${out}"
fi

# 10. --current pins what is installed, with no request.
_fresh_home
_stub_mise 2026.11.4
out="$(_pin bash 'mise-pin --current; echo "rc=$?"')"
if grep -q '^rc=0$' <<<"${out}" && grep -qx 'export WORKBENCH_MISE_VERSION="v2026.11.4"' "${OVERRIDES}" \
    && ! grep -q '^curl' "${CALLS}" && grep -qF 'wb tools install mise [WORKBENCH_MISE_VERSION=v2026.11.4]' "${CALLS}" \
    && grep -q 'is already installed\|mise pinned to v2026.11.4' <<<"${out}"; then
    ok "mise-pin --current: pins the installed version, makes no request"
else
    fail "--current: ${out} calls: $(tr '\n' ';' < "${CALLS}")"
fi
_fresh_home
out="$(_pin bash 'mise-pin --current; echo "rc=$?"')"
if grep -q '^rc=1$' <<<"${out}" && grep -q "no mise from workbench's install to pin" <<<"${out}" && [[ ! -e "${OVERRIDES}" ]]; then
    ok "mise-pin --current with no installed mise: says so, writes nothing"
else
    fail "--current without mise: ${out}"
fi

# Pinning again to the same release: still runs the install step.
_fresh_home
_stub_mise 2026.12.0
printf '\nexport WORKBENCH_MISE_VERSION="v2026.12.0"\n' > "${OVERRIDES}"
out="$(_pin bash 'mise-pin 2026.12.0; echo "rc=$?"')"
if grep -q '^rc=0$' <<<"${out}" && grep -q 'mise is already pinned to v2026.12.0' <<<"${out}" && grep -q '^wb tools install mise' "${CALLS}"; then
    ok "pinning the release that is already pinned and installed: says so, still runs the install step"
else
    fail "same pin: ${out}"
fi

# Going backwards asks first, when there is a terminal.
_fresh_home
_stub_mise 2026.12.14
out="$(_pin bash '_mise_pin_have_tty() { return 0; }; mise-pin 2026.11.0; echo "rc=$?"' PROMPT_ANSWER=n)"
if grep -q '^rc=1$' <<<"${out}" && grep -q '^prompt Replace mise 2026.12.14 with older v2026.11.0' "${CALLS}" \
    && grep -q 'No change' <<<"${out}" && [[ ! -e "${OVERRIDES}" ]] && ! grep -q '^wb ' "${CALLS}"; then
    ok "an older release than the installed one: asks, and 'n' changes nothing"
else
    fail "downgrade, no: ${out}"
fi
out="$(_pin bash '_mise_pin_have_tty() { return 0; }; mise-pin 2026.11.0; echo "rc=$?"' PROMPT_ANSWER=y)"
if grep -q '^rc=0$' <<<"${out}" && grep -qx 'export WORKBENCH_MISE_VERSION="v2026.11.0"' "${OVERRIDES}"; then
    ok "an older release than the installed one: 'y' pins it"
else
    fail "downgrade, yes: ${out}"
fi
_fresh_home
_stub_mise 2026.12.14
out="$(_pin bash 'mise-pin 2026.11.0; echo "rc=$?"')"
if grep -q '^rc=0$' <<<"${out}" && ! grep -q '^prompt' "${CALLS}"; then
    ok "an older release with no terminal: the explicit argument is enough, no prompt"
else
    fail "downgrade, no terminal: ${out}"
fi

# Arguments.
out="$(_pin bash 'mise-pin 2026.12.0 2026.12.1; echo "rc=$?"; mise-pin --bogus; echo "rc=$?"; mise-pin --help; echo "rc=$?"')"
if [[ "$(grep -c '^rc=2$' <<<"${out}")" == "2" ]] && grep -q '^rc=0$' <<<"${out}"; then
    ok "two arguments or an unknown option: usage and 2; --help: usage and 0"
else
    fail "arguments: ${out}"
fi

# 12. --show.
_fresh_home
_stub_mise 2026.12.14
printf '\nexport WORKBENCH_MISE_VERSION="v2026.12.0"\n' > "${OVERRIDES}"
mkdir -p "${HOME_T}/.local/lib/mise"
printf '%s\nmessage = "x"\n' "${MARKER}" > "${INSTRUCTIONS}"
out="$(_pin bash 'mise-pin --show; echo "rc=$?"')"
if grep -q '^rc=0$' <<<"${out}" && grep -qF "Pinned: v2026.12.0 (in ${OVERRIDES})" <<<"${out}" \
    && grep -q '^Installed: v2026.12.14' <<<"${out}" && grep -q '^Self-update: refused, by ' <<<"${out}" \
    && ! grep -q '^curl\|^wb ' "${CALLS}"; then
    ok "mise-pin --show: prints the pin, its file, the installed version and the self-update state; no request"
else
    fail "--show: ${out} calls: $(tr '\n' ';' < "${CALLS}")"
fi
_fresh_home
printf 'WORKBENCH_MISE_VERSION=v2026.1.0\n' > "${SETTINGS}"
out="$(_pin bash 'mise-pin --show' WORKBENCH_MISE_VERSION=v2026.1.0)"
if grep -q '^Pinned: v2026.1.0 (set in settings.sh line 1)$' <<<"${out}" && grep -q '^Installed: no mise' <<<"${out}"; then
    ok "mise-pin --show: a pin set in settings.sh is reported with its line"
else
    fail "--show with settings.sh: ${out}"
fi
_fresh_home
out="$(_pin bash 'mise-pin --show')"
if grep -q '^Pinned: no$' <<<"${out}"; then
    ok "mise-pin --show: Pinned: no when there is no pin"
else
    fail "--show, no pin: ${out}"
fi

# 11. mise-unpin leaves an instructions file that isn't workbench's.
_fresh_home
printf '\nexport WORKBENCH_MISE_VERSION="v2026.12.0"\n' > "${OVERRIDES}"
mkdir -p "${HOME_T}/.local/lib/mise"
printf '# written by hand\nmessage = "keep"\n' > "${INSTRUCTIONS}"
out="$(_pin bash 'mise-unpin; echo "rc=$?"')"
if grep -q '^rc=0$' <<<"${out}" && [[ "$(_pin_lines)" == "0" ]] && grep -q 'message = "keep"' "${INSTRUCTIONS}" \
    && grep -q "wasn't written by workbench" <<<"${out}"; then
    ok "mise-unpin leaves an instructions file without workbench's marker in place"
else
    fail "mise-unpin, foreign file: ${out}"
fi

# Not pinned: say so, and still clean up a leftover file workbench wrote.
_fresh_home
mkdir -p "${HOME_T}/.local/lib/mise"
printf '%s\nmessage = "x"\n' "${MARKER}" > "${INSTRUCTIONS}"
out="$(_pin bash 'mise-unpin; echo "rc=$?"')"
if grep -q '^rc=0$' <<<"${out}" && grep -q "mise isn't pinned" <<<"${out}" && [[ ! -e "${INSTRUCTIONS}" ]]; then
    ok "mise-unpin when nothing is pinned: says so, still removes a leftover file workbench wrote"
else
    fail "mise-unpin, not pinned: ${out}"
fi

# 13. The two files agree.
_fresh_home
out="$(env -i PATH="${SANDBOX_BIN}" HOME="${HOME_T}" XDG_CONFIG_HOME="${HOME_T}/.config" STUBS="${STUBS}" CALLS="${CALLS}" \
    INSTALLERS="${REPO_ROOT}/shell/installers.sh" PIN_SH="${REPO_ROOT}/shell/mise-pin.sh" \
    bash -c 'eval "${STUBS}"; source "${INSTALLERS}"; source "${PIN_SH}"
        [ "${_MISE_VERSION_RE}" = "$(_mise_pin_version_regex)" ] && echo "regex=same" || echo "regex=DIFFERENT"
        [ "${_MISE_PIN_MARKER}" = "$(_mise_pin_marker)" ] && echo "marker=same" || echo "marker=DIFFERENT"
        [ "$(_mise_instructions_file)" = "$(_mise_pin_instructions_file)" ] && echo "file=same" || echo "file=DIFFERENT"
        for v in 2026.12.0 v2026.12.0 2026.1.0 v2026.12 26.12.0 2026.12.0x " 2026.12.0" "v2026.1; rm" "" vv2026.12.0 2026.12.0.1; do
            a=0; grep -Eq "${_MISE_VERSION_RE}" <<< "${v}" && a=1
            b=0; _mise_pin_normalise "${v}" >/dev/null && b=1
            [ "${a}" = "${b}" ] || echo "accepts-differ=${v}"
        done
        echo "done"' 2>&1)"
if grep -q '^regex=same$' <<<"${out}" && grep -q '^marker=same$' <<<"${out}" && grep -q '^file=same$' <<<"${out}" \
    && ! grep -q 'accepts-differ' <<<"${out}" && grep -q '^done$' <<<"${out}"; then
    ok "shell/mise-pin.sh and shell/installers.sh: identical version pattern, marker and instructions file, same verdict on 12 sample inputs"
else
    fail "pin and installer rules differ: ${out}"
fi

# Ownership: the same answer from both definitions on five stubbed hosts.
mkdir -p "${WORK}/foreign" "${WORK}/pm"
printf '#!/bin/sh\n' > "${WORK}/foreign/mise"; chmod 0755 "${WORK}/foreign/mise"
agree=true; seen=""
for setup in \
    ':' \
    'mkdir -p "${HOME}/.local/bin"; : > "${HOME}/.local/bin/mise"' \
    'PATH="${WORK}/foreign:${PATH}"; brew() { return 0; }' \
    'PATH="${WORK}/foreign:${PATH}"; pacman() { return 0; }' \
    'PATH="${WORK}/foreign:${PATH}"'; do
    _fresh_home
    res="$(env -i PATH="${SANDBOX_BIN}" HOME="${HOME_T}" XDG_CONFIG_HOME="${HOME_T}/.config" STUBS="${STUBS}" CALLS="${CALLS}" WORK="${WORK}" \
        INSTALLERS="${REPO_ROOT}/shell/installers.sh" PIN_SH="${REPO_ROOT}/shell/mise-pin.sh" SETUP="${setup}" \
        bash -c 'eval "${STUBS}"; source "${INSTALLERS}"; source "${PIN_SH}"; eval "${SETUP}"; printf "%s|%s" "$(_mise_owner)" "$(_mise_pin_owner)"' 2>&1)"
    seen="${seen} ${res%%|*}"
    [[ "${res%%|*}" == "${res##*|}" ]] || agree=false
done
if [[ "${agree}" == "true" && "${seen}" == " none release brew pacman other:${WORK}/foreign/mise" ]]; then
    ok "_mise_owner (installers.sh) and _mise_pin_owner (mise-pin.sh) agree on none, release, brew, pacman and other"
else
    fail "owner checks: agree=${agree} saw:${seen}"
fi

echo
echo "==============================="
echo "Total OK/FAIL checks: ${check_no}, failed: ${FAILED}"
echo "==============================="
[[ "${FAILED}" -eq 0 ]]
