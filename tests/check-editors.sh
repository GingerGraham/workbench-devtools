#!/usr/bin/env bash
# tests/check-editors.sh — workbench-devtools
# The VS Code and Zed installers, against stubbed package managers: no
# network, no root, nothing installed. /etc is redirected through
# _WB_TEST_SYSROOT and HOME is a scratch folder.
# Test snippets are single-quoted on purpose: the inner shell expands them.
# shellcheck disable=SC2016
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/devtools-editors.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT
CALLS="${WORK}/calls.log"
ROOT="${WORK}/root"
HOME_DIR="${WORK}/home"

# Only the basic tools the installers call, so nothing on the host (rpm,
# dpkg, brew, flatpak, a real `code` or `zed`) can leak into a case.
SANDBOX_BIN="${WORK}/bin"
mkdir -p "${SANDBOX_BIN}"
for _name in bash sh cat grep sed awk head tail tr sort tee mkdir rm mv cp ln \
             readlink mktemp tar gzip chmod touch dirname basename env; do
    # The system's own binary first: a wrapper on PATH may need more than the
    # sandbox holds.
    _path="/bin/${_name}"
    [[ -x "${_path}" ]] || _path="$(type -P "${_name}" || true)"
    [[ "${_path}" == /* ]] && ln -s "${_path}" "${SANDBOX_BIN}/${_name}"
done
unset _name _path

# _reset — a clean /etc and HOME for the next case.
_reset() {
    rm -rf "${ROOT}" "${HOME_DIR}"
    mkdir -p "${ROOT}/etc/yum.repos.d" "${ROOT}/etc/apt/sources.list.d" \
        "${ROOT}/etc/apt/preferences.d" "${HOME_DIR}"
}

# _run <snippet>
# Runs <snippet> in a fresh bash with the Core API and package managers
# stubbed. Every stubbed command appends "<name> <args>" to ${CALLS}. A case
# adds a command to the host by defining a function for it.
_run() {
    : > "${CALLS}"
    env -i PATH="${SANDBOX_BIN}" HOME="${HOME_DIR}" CALLS="${CALLS}" WORK="${WORK}" \
        _WB_TEST_SYSROOT="${ROOT}" EDITORS="${REPO_ROOT}/shell/installers-editors.sh" SNIPPET="$1" \
        bash -c '
            set -o pipefail
            log_info()  { echo "[INFO] $*"; }
            log_warn()  { echo "[WARN] $*"; }
            log_error() { echo "[ERROR] $*"; }
            log_debug() { :; }
            record() { echo "$*" >> "${CALLS}"; }
            get-elevation-command() { echo ""; }
            _wb_dnf_vendor_repo() { record "_wb_dnf_vendor_repo $*"; }
            _wb_rpm_import_pinned_key() { record "_wb_rpm_import_pinned_key $*"; }
            _wb_apt_keyring_pinned() { record "_wb_apt_keyring_pinned $*"; }
            source "${EDITORS}"
            eval "${SNIPPET}"
        ' 2>&1
}

_called()     { grep -qF -- "$1" "${CALLS}"; }
_calls_line() { tr '\n' ';' < "${CALLS}"; }
_report()     { fail "$1: rc=${rc:-?}, calls: $(_calls_line) output: ${out:-}"; }

# Stubs shared by cases, prefixed to a snippet.
FEDORA='WORKBENCH_OS=Linux WORKBENCH_DISTRO=rhel
    rpm() { record "rpm $*"; [[ "$2" == --whatprovides ]]; }
    dnf() { record "dnf $*"; }
'
DEBIAN='WORKBENCH_OS=Linux WORKBENCH_DISTRO=debian
    apt-get() { record "apt-get $*"; }
    apt-cache() { :; }
    debconf-set-selections() { while IFS= read -r line; do record "debconf $line"; done; }
    dpkg() { echo amd64; }
    ldconfig() { echo "	libssl.so.3 (libc6,x86-64) => /lib/libssl.so.3"; }
'

PIN="BC528686B50D79E339D3721CEB3E94ADBE1229CF"

# ── VS Code on Fedora ──

_reset
out="$(_run "${FEDORA} install-vscode")"; rc=$?
if [[ "${rc}" -eq 0 ]] \
    && grep -q "^_wb_dnf_vendor_repo --id vscode .*--fingerprint ${PIN} --include code --include code-insiders$" "${CALLS}" \
    && _called "dnf install -y --refresh code"; then
    ok "Fedora: pinned repo with both packages allowed, then dnf install code"
else
    _report "Fedora fresh install"
fi

if ! _called "libssl" || ! grep -q '^dnf install -y libssl' "${CALLS}"; then
    ok "Fedora with libssl.so.3: no second dnf call"
else
    _report "Fedora with libssl.so.3"
fi

_reset
printf '[code]\nbaseurl=https://packages.microsoft.com/yumrepos/vscode\n' > "${ROOT}/etc/yum.repos.d/vscode.repo"
out="$(_run "${FEDORA} install-vscode")"; rc=$?
if [[ "${rc}" -eq 0 ]] && grep -q 'Replacing /etc/yum.repos.d/vscode.repo' <<<"${out}"; then
    ok "Fedora: says it replaces a vscode.repo workbench did not write"
else
    _report "Fedora with a hand-made vscode.repo"
fi

_reset
printf '[code]\nbaseurl=https://packages.microsoft.com/yumrepos/vscode\n' > "${ROOT}/etc/yum.repos.d/code.repo"
before="$(cat "${ROOT}/etc/yum.repos.d/code.repo")"
out="$(_run "${FEDORA} install-vscode")"; rc=$?
if [[ "${rc}" -eq 0 ]] && grep -q '\[WARN\] /etc/yum.repos.d/code.repo also points' <<<"${out}" \
    && [[ "$(cat "${ROOT}/etc/yum.repos.d/code.repo")" == "${before}" ]]; then
    ok "Fedora: warns about a second repo file for the same URL and leaves it"
else
    _report "Fedora with a second repo file"
fi

NO_SSL='WORKBENCH_OS=Linux WORKBENCH_DISTRO=rhel
    rpm() { record "rpm $*"; return 1; }
'
_reset
out="$(_run "${NO_SSL} dnf() { record \"dnf \$*\"; }; install-vscode")"; rc=$?
if [[ "${rc}" -eq 0 ]] && _called "dnf install -y libssl.so.3()(64bit)"; then
    ok "Fedora without libssl.so.3: installs it"
else
    _report "Fedora without libssl.so.3"
fi

_reset
out="$(_run "${NO_SSL} dnf() { record \"dnf \$*\"; [[ \"\$*\" != *libssl* ]]; }; install-vscode")"; rc=$?
if [[ "${rc}" -eq 0 ]] && grep -q 'Signature verification failed' <<<"${out}"; then
    ok "Fedora where libssl.so.3 will not install: warns and still succeeds"
else
    _report "Fedora with a failing libssl install"
fi

_reset
out="$(_run "${FEDORA} zypper() { record \"zypper \$*\"; }; install-vscode")"; rc=$?
if [[ "${rc}" -eq 0 ]] && _called "dnf install -y --refresh code" && ! _called "zypper"; then
    ok "Fedora with zypper present: still the dnf route"
else
    _report "Fedora with zypper present"
fi

# ── VS Code on Debian ──

_reset
printf 'deb [arch=amd64] https://packages.microsoft.com/repos/code stable main\n' \
    > "${ROOT}/etc/apt/sources.list.d/vscode.list"
out="$(_run "${DEBIAN} install-vscode")"; rc=$?
if [[ "${rc}" -eq 0 ]] \
    && _called "debconf code code/add-microsoft-repo boolean false" \
    && _called "debconf code-insiders code-insiders/add-microsoft-repo boolean false" \
    && grep -q '^Signed-By: /etc/apt/keyrings/workbench-vscode.gpg$' "${ROOT}/etc/apt/sources.list.d/vscode.sources" \
    && [[ ! -e "${ROOT}/etc/apt/sources.list.d/vscode.list" ]] \
    && _called "_wb_apt_keyring_pinned https://packages.microsoft.com/keys/microsoft.asc /etc/apt/keyrings/workbench-vscode.gpg ${PIN}" \
    && _called "apt-get install -y code"; then
    ok "Debian: debconf answered for both editions, vscode.sources written, vscode.list removed"
else
    _report "Debian fresh install"
fi

if [[ ! -e "${ROOT}/etc/apt/preferences.d/workbench-code" ]]; then
    ok "Debian with one source for code: no apt pin"
else
    fail "Debian wrote an apt pin without a second source"
fi

_reset
printf 'deb https://packages.microsoft.com/repos/code stable main\n' \
    > "${ROOT}/etc/apt/sources.list.d/other.list"
out="$(_run "${DEBIAN} install-vscode")"; rc=$?
if [[ "${rc}" -eq 0 ]] && grep -q '/etc/apt/sources.list.d/other.list already adds' <<<"${out}" \
    && [[ ! -e "${ROOT}/etc/apt/sources.list.d/vscode.sources" ]] \
    && ! _called "debconf" && ! _called "_wb_apt_keyring_pinned"; then
    ok "Debian with another file naming the repository: uses it, adds no source, key or debconf answer"
else
    _report "Debian with another source file"
fi

_reset
out="$(_run "${DEBIAN} apt-cache() { echo ' code | 1.0 | http://apt.pop-os.org/release jammy/main'; }; install-vscode")"; rc=$?
if [[ "${rc}" -eq 0 ]] && grep -q '^Pin-Priority: 990$' "${ROOT}/etc/apt/preferences.d/workbench-code"; then
    ok "Debian with a second source for code: pins Microsoft's at 990"
else
    _report "Debian with a second source for code"
fi

_reset
out="$(_run "${DEBIAN} rpm() { record \"rpm \$*\"; return 1; }; install-vscode")"; rc=$?
if [[ "${rc}" -eq 0 ]] && ! grep -q 'libssl' <<<"${out}"; then
    ok "Debian with rpm installed: the library check uses ldconfig, no false warning"
else
    _report "Debian with rpm installed"
fi

# ── openSUSE and Arch ──

_reset
out="$(_run 'WORKBENCH_OS=Linux WORKBENCH_DISTRO=suse
    rpm() { record "rpm $*"; [[ "$2" == --whatprovides ]]; }
    zypper() {
        record "zypper $*"
        [[ "$*" == *"lr -u"* ]] && echo "3 | my-code | VS Code | Yes | ( p) Yes | Yes | https://packages.microsoft.com/yumrepos/vscode"
        return 0
    }
    install-vscode')"; rc=$?
if [[ "${rc}" -eq 0 ]] && ! _called "zypper addrepo" \
    && _called "zypper --non-interactive install --from my-code code"; then
    ok "openSUSE with the repository under another alias: uses it, adds none"
else
    _report "openSUSE with an existing alias"
fi

ARCH='WORKBENCH_OS=Linux WORKBENCH_DISTRO=arch
    ldconfig() { echo "	libssl.so.3 (libc6,x86-64) => /lib/libssl.so.3"; }
    yay() { record "yay $*"; }
'
_reset
out="$(_run "${ARCH} pacman() { record \"pacman \$*\"; return 1; }; install-vscode")"; rc=$?
if [[ "${rc}" -ne 0 ]] && grep -q 'yay -S visual-studio-code-bin' <<<"${out}" \
    && ! _called "yay " && ! _called "pacman -S "; then
    ok "Arch with AUR off: prints the yay command, installs nothing"
else
    _report "Arch with AUR off"
fi

_reset
out="$(_run "${ARCH} pacman() { record \"pacman \$*\"; [[ \"\$1\" != -Q ]]; }; install-vscode-insiders")"; rc=$?
if [[ "${rc}" -eq 0 ]] && _called "pacman -S --needed --noconfirm visual-studio-code-insiders-bin"; then
    ok "Arch with the package in a configured repository: pacman, no AUR setting needed"
else
    _report "Arch with a repository package"
fi

# ── WSL and macOS ──

_reset
out="$(_run "${FEDORA} WORKBENCH_WSL=true; rpm() { return 1; }; install-vscode")"; rc=$?
if [[ "${rc}" -ne 0 ]] && grep -q 'this is WSL' <<<"${out}" && [[ ! -s "${CALLS}" ]]; then
    ok "WSL, not installed: refused, nothing run"
else
    _report "WSL fresh install"
fi

_reset
printf '#!/bin/sh\nexit 0\n' > "${SANDBOX_BIN}/code"; chmod +x "${SANDBOX_BIN}/code"
out="$(_run 'WORKBENCH_OS=Linux WORKBENCH_WSL=true; rpm() { return 1; }; installed-vscode')"; rc=$?
rm -f "${SANDBOX_BIN}/code"
if [[ "${rc}" -eq 1 ]]; then
    ok "a code on PATH alone (WSL's Windows one) is not an install"
else
    _report "installed-vscode with only code on PATH"
fi

_reset
out="$(_run 'WORKBENCH_OS=Mac; install-vscode')"; rc=$?
if [[ "${rc}" -ne 0 ]] && grep -q 'brew is required on macOS' <<<"${out}"; then
    ok "macOS without Homebrew: stops with the Homebrew message"
else
    _report "macOS without Homebrew"
fi

_reset
mkdir -p "${HOME_DIR}/Applications/Visual Studio Code.app"
out="$(_run 'WORKBENCH_OS=Mac; install-vscode')"; rc=$?
if [[ "${rc}" -eq 0 ]] && grep -q 'updates itself' <<<"${out}"; then
    ok "macOS app installed without Homebrew: left alone"
else
    _report "macOS app without Homebrew"
fi

# ── Zed on Linux ──

# A release archive with the layout of Zed's own, and the API response for it.
mkdir -p "${WORK}/src/zed.app/bin" "${WORK}/src/zed.app/share/applications"
printf '#!/bin/sh\necho "Zed 1.31.0 abc"\n' > "${WORK}/src/zed.app/bin/zed"
chmod +x "${WORK}/src/zed.app/bin/zed"
printf '[Desktop Entry]\nTryExec=zed\nExec=zed %%U\nIcon=zed\n' \
    > "${WORK}/src/zed.app/share/applications/dev.zed.Zed.desktop"
tar -czf "${WORK}/zed.tar.gz" -C "${WORK}/src" zed.app

GOOD="0123456789012345678901234567890123456789012345678901234567890123"

# _wb_fetch_verified stands in for core's: it accepts only ${GOOD}.
ZED="WORKBENCH_OS=Linux WORKBENCH_DISTRO=rhel WORKBENCH_ARCH=x86_64
    curl() { record \"curl \$*\"; echo '{\"tag_name\": \"v1.31.0\"}'; }
    _wb_gh_release_asset_url() { echo https://example.invalid/zed-linux-x86_64.tar.gz; }
    _wb_gh_asset_digest() { echo ${GOOD}; }
    _wb_fetch_verified() {
        record \"_wb_fetch_verified \$*\"
        [[ \"\$3\" == ${GOOD} ]] && cp \"\${WORK}/zed.tar.gz\" \"\$2\"
    }
"

# _fake_zed <version> — an existing release install.
_fake_zed() {
    mkdir -p "${HOME_DIR}/.local/zed.app/bin"
    printf '#!/bin/sh\necho "Zed %s abc"\n' "$1" > "${HOME_DIR}/.local/zed.app/bin/zed"
    chmod +x "${HOME_DIR}/.local/zed.app/bin/zed"
}
_no_staging() { ! compgen -G "${HOME_DIR}/.local/.zed-install.*" >/dev/null; }

_reset
out="$(_run "${ZED} install-zed")"; rc=$?
entry="${HOME_DIR}/.local/share/applications/dev.zed.Zed.desktop"
if [[ "${rc}" -eq 0 && -x "${HOME_DIR}/.local/zed.app/bin/zed" ]] \
    && [[ "$(readlink "${HOME_DIR}/.local/bin/zed")" == "${HOME_DIR}/.local/zed.app/bin/zed" ]] \
    && grep -q "^Exec=${HOME_DIR}/.local/zed.app/bin/zed %U$" "${entry}" \
    && grep -q "^Icon=${HOME_DIR}/.local/zed.app/share/icons/hicolor/512x512/apps/zed.png$" "${entry}" \
    && _no_staging; then
    ok "Zed fresh: app folder, link, desktop entry with absolute paths, no staging folder left"
else
    _report "Zed fresh install"
fi

for have in 1.31.0 1.32.0; do
    _reset
    _fake_zed "${have}"
    out="$(_run "${ZED} install-zed")"; rc=$?
    if [[ "${rc}" -eq 0 ]] && ! _called "_wb_fetch_verified" && grep -q "Zed ${have} is up to date" <<<"${out}"; then
        ok "Zed ${have} installed, 1.31.0 released: nothing downloaded"
    else
        _report "Zed ${have} already current or newer"
    fi
done

_reset
_fake_zed 1.30.0
out="$(_run "${ZED} install-zed")"; rc=$?
if [[ "${rc}" -eq 0 ]] && grep -q '1.31.0' "${HOME_DIR}/.local/zed.app/bin/zed" && _no_staging; then
    ok "Zed older: replaced"
else
    _report "Zed upgrade"
fi

for bad in 'echo ffff' ':'; do
    _reset
    _fake_zed 1.30.0
    out="$(_run "${ZED} _wb_gh_asset_digest() { ${bad}; }; install-zed")"; rc=$?
    if [[ "${rc}" -ne 0 ]] && grep -q '1.30.0' "${HOME_DIR}/.local/zed.app/bin/zed" && _no_staging; then
        ok "Zed with a wrong or missing SHA-256 (${bad}): fails, existing install untouched"
    else
        _report "Zed bad digest (${bad})"
    fi
done

_reset
printf '#!/bin/sh\nexit 0\n' > "${SANDBOX_BIN}/zed"; chmod +x "${SANDBOX_BIN}/zed"
out="$(_run 'WORKBENCH_OS=Linux; installed-zed')"; rc=$?
rm -f "${SANDBOX_BIN}/zed"
if [[ "${rc}" -eq 1 ]]; then
    ok "another zed on PATH (OpenZFS's daemon) is not Zed"
else
    _report "installed-zed with a foreign zed"
fi

_reset
mkdir -p "${HOME_DIR}/.local/bin"
echo "mine" > "${HOME_DIR}/.local/bin/zed"
out="$(_run "${ZED} install-zed")"; rc=$?
if [[ "${rc}" -eq 0 && "$(cat "${HOME_DIR}/.local/bin/zed")" == "mine" ]] && grep -q "is not Zed's" <<<"${out}"; then
    ok "a ~/.local/bin/zed that is not Zed's is left, with a warning"
else
    _report "Zed with a foreign ~/.local/bin/zed"
fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
else
    echo "${FAILED} of ${check_no} checks failed."
    exit 1
fi
