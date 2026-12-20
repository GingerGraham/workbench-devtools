#!/usr/bin/env bash
# tests/check-installers.sh — workbench-devtools
# Plain bash, numbered OK:/FAIL: checks, matching workbench-core's
# tests/check-*.sh convention (no framework). Runs the installers and shell
# files against stubbed commands: no network, no root, nothing installed.
# Test snippets are single-quoted on purpose: the inner shell expands them.
# shellcheck disable=SC2016
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/devtools-installers.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT
CALLS="${WORK}/calls.log"

# A PATH of the host's tools minus snap: a runner with snapd installed
# (GitHub's ubuntu images) would otherwise make install-snapd skip
# straight to "snap binary already present".
SANDBOX_BIN="${WORK}/bin"
mkdir -p "${SANDBOX_BIN}"
for _tool in /usr/bin/* /bin/*; do
    _name="$(basename "${_tool}")"
    case "${_name}" in snap|snapctl|mise) continue ;; esac
    [[ -e "${SANDBOX_BIN}/${_name}" ]] || ln -s "${_tool}" "${SANDBOX_BIN}/${_name}"
done
unset _tool _name

# GnuPG is not under /usr/bin everywhere (Homebrew keeps it elsewhere), so the
# loop above can miss it. Add a small wrapper per GnuPG tool that runs the
# host's own binary by absolute path; a symlink would break the tools' search
# for each other next to themselves.
for _name in gpg gpgv gpgconf gpg-agent dirmngr gpg-connect-agent; do
    _host_tool="$(command -v "${_name}" 2>/dev/null || true)"
    if [[ -n "${_host_tool}" && ! -e "${SANDBOX_BIN}/${_name}" ]]; then
        printf '#!/bin/sh\nexec "%s" "$@"\n' "${_host_tool}" > "${SANDBOX_BIN}/${_name}"
        chmod +x "${SANDBOX_BIN}/${_name}"
    fi
done
unset _name _host_tool

# _run <snippet>
# Runs <snippet> in a fresh bash with Core API and external commands
# stubbed; every stubbed command appends "<name> <args>" to ${CALLS}.
# Prints the snippet's output (logs included); returns its status.
_run() {
    : > "${CALLS}"
    # shellcheck disable=SC2016 # expanded by the inner shell, not here
    env -i PATH="${SANDBOX_BIN}" HOME="${WORK}/home" CALLS="${CALLS}" WORK="${WORK}" \
        FIXTURES="${REPO_ROOT}/tests/fixtures" INSTALLERS="${REPO_ROOT}/shell/installers.sh" SNIPPET="$1" \
        bash -c '
            log_info()  { echo "[INFO] $*"; }
            log_warn()  { echo "[WARN] $*"; }
            log_error() { echo "[ERROR] $*"; }
            log_debug() { :; }
            get-elevation-command() { echo ""; }
            for _c in curl zypper yay makepkg git pacman apt-get dnf yum systemctl; do
                eval "${_c}() { echo \"${_c} \$*\" >> \"\${CALLS}\"; return 1; }"
            done
            source "${INSTALLERS}"
            eval "${SNIPPET}"
        ' 2>&1
}

mkdir -p "${WORK}/home"

# ── Microsoft Edit: EDIT_VERSION, no positional arguments (D102) ──

if _run 'declare -f install-edit-version >/dev/null' >/dev/null; then
    fail "install-edit-version still defined -- the version pin is EDIT_VERSION"
else
    ok "install-edit-version is gone"
fi

out="$(_run 'WORKBENCH_OS=Linux WORKBENCH_ARCH=x86_64 EDIT_VERSION="v2; rm -rf x" install-edit')"; rc=$?
if [[ "${rc}" -ne 0 ]] && grep -q 'EDIT_VERSION must look like v2.0.0' <<<"${out}" && ! grep -q '^curl' "${CALLS}"; then
    ok "install-edit rejects a malformed EDIT_VERSION before any request"
else
    fail "install-edit with a malformed EDIT_VERSION: rc=${rc}, calls: $(tr '\n' ';' < "${CALLS}") output: ${out}"
fi

_run 'WORKBENCH_OS=Linux WORKBENCH_ARCH=x86_64 EDIT_VERSION=v2.0.0 install-edit' >/dev/null
if grep -q '^curl -fsS https://api.github.com/repos/microsoft/edit/releases/tags/v2.0.0$' "${CALLS}"; then
    ok "EDIT_VERSION=v2.0.0 queries that release's tag"
else
    fail "EDIT_VERSION=v2.0.0 did not query releases/tags/v2.0.0: $(tr '\n' ';' < "${CALLS}")"
fi

out="$(_run 'WORKBENCH_OS=Linux WORKBENCH_ARCH=x86_64 install-edit')"; rc=$?
if [[ "${rc}" -ne 0 ]] \
    && grep -q '^curl -fsS https://api.github.com/repos/microsoft/edit/releases/latest$' "${CALLS}" \
    && grep -q 'could not query the latest release' <<<"${out}"; then
    ok "without EDIT_VERSION, install-edit queries the latest release and fails loudly when that fails"
else
    fail "install-edit without EDIT_VERSION: rc=${rc}, calls: $(tr '\n' ';' < "${CALLS}") output: ${out}"
fi

# ── snapd on openSUSE: never auto-import the repo's key (N8) ──

if grep -vE '^[[:space:]]*#' "${REPO_ROOT}/shell/installers.sh" | grep -q -- '--gpg-auto-import-keys'; then  # pattern-scan:ignore -- test asserts the flag is absent
    fail "shell/installers.sh still passes --gpg-auto-import-keys"  # pattern-scan:ignore -- test failure message
else
    ok "no --gpg-auto-import-keys in shell/installers.sh"  # pattern-scan:ignore -- test success message
fi

# shellcheck disable=SC2016 # expanded by the inner shell, not here
out="$(_run 'zypper() { echo "zypper $*" >> "${CALLS}"; [[ "$1" == lr ]] && echo "1 | repo-oss | Main"; return 0; }
             WORKBENCH_OS=Linux WORKBENCH_DISTRO=suse install-snapd')"; rc=$?
if [[ "${rc}" -ne 0 ]] && ! grep -qE '^zypper (addrepo|.*refresh|install)' "${CALLS}" \
    && grep -q 'zypper addrepo --refresh https://download.opensuse.org/repositories/system:/snappy/' <<<"${out}" \
    && grep -q "run 'wb tools install snapd' again" <<<"${out}"; then
    ok "openSUSE without the snappy repo: prints the commands, adds nothing, returns 1"
else
    fail "openSUSE without the snappy repo: rc=${rc}, calls: $(tr '\n' ';' < "${CALLS}") output: ${out}"
fi

# shellcheck disable=SC2016 # expanded by the inner shell, not here
out="$(_run 'zypper() { echo "zypper $*" >> "${CALLS}"; [[ "$1" == lr ]] && echo "9 | snappy | snappy"; return 0; }
             WORKBENCH_OS=Linux WORKBENCH_DISTRO=suse install-snapd')"
if grep -q '^zypper install -y snapd$' "${CALLS}" && ! grep -qE '^zypper (addrepo|.*refresh)' "${CALLS}"; then
    ok "openSUSE with the snappy repo present: installs snapd, touches no repo or key"
else
    fail "openSUSE with the snappy repo present: calls: $(tr '\n' ';' < "${CALLS}") output: ${out}"
fi

# ── snapd on Arch: AUR only with WORKBENCH_ALLOW_AUR=true (D100) ──

out="$(_run 'WORKBENCH_OS=Linux WORKBENCH_DISTRO=arch install-snapd')"; rc=$?
if [[ "${rc}" -ne 0 ]] && ! grep -qE '^(yay|git|makepkg) ' "${CALLS}" \
    && grep -q 'yay -S snapd' <<<"${out}" && grep -q 'WORKBENCH_ALLOW_AUR=true' <<<"${out}"; then
    ok "Arch without WORKBENCH_ALLOW_AUR: prints 'yay -S snapd', builds nothing, returns 1"
else
    fail "Arch without WORKBENCH_ALLOW_AUR: rc=${rc}, calls: $(tr '\n' ';' < "${CALLS}") output: ${out}"
fi

_run 'WORKBENCH_OS=Linux WORKBENCH_DISTRO=arch WORKBENCH_ALLOW_AUR=true install-snapd' >/dev/null
if grep -q '^yay -S --noconfirm snapd$' "${CALLS}"; then
    ok "Arch with WORKBENCH_ALLOW_AUR=true: uses yay"
else
    fail "Arch with WORKBENCH_ALLOW_AUR=true did not run yay: $(tr '\n' ';' < "${CALLS}")"
fi

# ── shell/development.sh: no tfenv wiring (D103) ──

mkdir -p "${WORK}/home/.tfenv/bin"
for sh in bash zsh; do
    command -v "${sh}" &>/dev/null || { echo "SKIP: ${sh} not installed -- development.sh tfenv check"; continue; }
    # shellcheck disable=SC2016 # expanded by the inner shell, not here
    out="$(env -i PATH="${SANDBOX_BIN}" HOME="${WORK}/home" "${sh}" -c \
        'log_debug() { :; }; source "$1"; printf "%s|%s\n" "${TFENV_ROOT:-}" "${PATH}"' _ \
        "${REPO_ROOT}/shell/development.sh" 2>&1)"
    if [[ "${out}" != *".tfenv"* ]]; then
        ok "${sh}: development.sh leaves ~/.tfenv off PATH and TFENV_ROOT unset"
    else
        fail "${sh}: development.sh still wires tfenv: ${out}"
    fi
done

# ── shell/devtools.sh: nvm availability carries its reason ──

for sh in bash zsh; do
    command -v "${sh}" &>/dev/null || { echo "SKIP: ${sh} not installed -- devtools.sh availability check"; continue; }
    # shellcheck disable=SC2016 # expanded by the inner shell, not here
    out="$(env -i PATH="${SANDBOX_BIN}" HOME="${WORK}/home" "${sh}" -c \
        '_wb_alias_availability() { printf "<%s>" "$@"; echo; }; source "$1"' _ \
        "${REPO_ROOT}/shell/devtools.sh" 2>&1)"
    if [[ "${out}" == "<--needs><nvm (~/.nvm/nvm.sh)><--install><nvm><_nvm_present><nvm><node><npm><npx>" ]]; then
        ok "${sh}: nvm/node/npm/npx declare --needs \"nvm (~/.nvm/nvm.sh)\" --install nvm"
    else
        fail "${sh}: devtools.sh availability declaration: ${out}"
    fi
done

# ── install-nvm / installed-nvm: where nvm lives when NVM_DIR is not inherited ──
# `wb tools` runs installers in a subshell of the wb process, which is a
# child of the user's shell and so only sees exported variables. With
# NVM_DIR lost, the XDG location nvm's own installer uses must still be found.

_nvm_home="${WORK}/nvm-home"
mkdir -p "${_nvm_home}/xdg/nvm" "${_nvm_home}/plain"
echo '# fake nvm.sh' > "${_nvm_home}/xdg/nvm/nvm.sh"

# _nvm_dir_with <env assignments...> — prints the directory _nvm_dir picks.
_nvm_dir_with() {
    # shellcheck disable=SC2016 # expanded by the inner shell, not here
    env -i PATH="${SANDBOX_BIN}" "$@" INSTALLERS="${REPO_ROOT}/shell/installers.sh" \
        bash -c 'source "${INSTALLERS}" >/dev/null 2>&1; _nvm_dir' 2>&1
}

out="$(_nvm_dir_with HOME="${_nvm_home}/plain" NVM_DIR=/explicit/nvm XDG_CONFIG_HOME="${_nvm_home}/xdg")"
if [[ "${out}" == "/explicit/nvm" ]]; then
    ok "_nvm_dir: an inherited NVM_DIR wins"
else
    fail "_nvm_dir: NVM_DIR was not honoured: ${out}"
fi

out="$(_nvm_dir_with HOME="${_nvm_home}/plain" XDG_CONFIG_HOME="${_nvm_home}/xdg")"
if [[ "${out}" == "${_nvm_home}/xdg/nvm" ]]; then
    ok "_nvm_dir: NVM_DIR unset, XDG_CONFIG_HOME/nvm exists: uses the XDG location"
else
    fail "_nvm_dir: expected the XDG location, got: ${out}"
fi

out="$(_nvm_dir_with HOME="${_nvm_home}/plain" XDG_CONFIG_HOME="${_nvm_home}/no-such-dir")"
if [[ "${out}" == "${_nvm_home}/plain/.nvm" ]]; then
    ok "_nvm_dir: XDG_CONFIG_HOME/nvm missing: falls back to ~/.nvm"
else
    fail "_nvm_dir: expected ~/.nvm, got: ${out}"
fi

out="$(_nvm_dir_with HOME="${_nvm_home}/plain")"
if [[ "${out}" == "${_nvm_home}/plain/.nvm" ]]; then
    ok "_nvm_dir: NVM_DIR and XDG_CONFIG_HOME unset: ~/.nvm"
else
    fail "_nvm_dir: expected ~/.nvm, got: ${out}"
fi

# shellcheck disable=SC2016 # expanded by the inner shell, not here
if env -i PATH="${SANDBOX_BIN}" HOME="${_nvm_home}/plain" XDG_CONFIG_HOME="${_nvm_home}/xdg" \
    INSTALLERS="${REPO_ROOT}/shell/installers.sh" \
    bash -c 'source "${INSTALLERS}" >/dev/null 2>&1; installed-nvm'; then
    ok "installed-nvm: finds nvm.sh in the XDG location when NVM_DIR is unset"
else
    fail "installed-nvm: missed nvm.sh in XDG_CONFIG_HOME/nvm"
fi

# ── mise ─────────────────────────────────────────────────────────────────────
# Stubs stand in for core's download helpers (this repo's tests run without
# workbench-core), and for the network. Checks that need real signatures make
# throwaway keys in a temporary GNUPGHOME; without gpg they print "skipped".

# read -d '' rather than $(cat <<EOF): bash 3.2 mis-parses a here-document with
# unbalanced parentheses (a case pattern) inside a command substitution.
IFS= read -r -d '' _MISE_CORE_STUBS <<'EOF' || true
# What core's _wb_gh_release_asset_url does: the first browser_download_url
# matching an ERE.
_wb_gh_release_asset_url() {
    printf '%s\n' "$1" | grep -oE '"browser_download_url": *"[^"]+"' \
        | sed -E 's/.*"(https[^"]+)"/\1/' | grep -E "$2" | head -1
}
# What core's _wb_gh_asset_digest does, for one asset: the digest that follows
# the asset's own download URL in the stub JSON (MISE_TEST_GH_DIGEST).
_wb_gh_asset_digest() { printf '%s' "${MISE_TEST_GH_DIGEST:-}"; }
_download_file_robust() { echo "download $1" >> "${CALLS}"; command cp "${MISE_TEST_ASC}" "$2"; }
_wb_fetch_verified() {
    echo "fetch $1 $3" >> "${CALLS}"
    command cp "${MISE_TEST_ARCHIVE}" "$2"
}
EOF

# ── Rejected before any request ──

out="$(_run 'MISE_VERSION="v2026.1; rm -rf x" install-mise')"; rc=$?
if [[ "${rc}" -ne 0 ]] && grep -q 'MISE_VERSION must look like' <<<"${out}" && ! grep -q '^curl' "${CALLS}"; then
    ok "install-mise rejects a malformed MISE_VERSION before any request"
else
    fail "install-mise with a malformed MISE_VERSION: rc=${rc}, calls: $(tr '\n' ';' < "${CALLS}") output: ${out}"
fi

out="$(_run 'WORKBENCH_MISE_VERSION="2026.1; rm -rf x" install-mise')"; rc=$?
if [[ "${rc}" -ne 0 ]] && grep -q 'WORKBENCH_MISE_VERSION must look like' <<<"${out}" && ! grep -q '^curl' "${CALLS}"; then
    ok "install-mise rejects a malformed WORKBENCH_MISE_VERSION before any request"
else
    fail "install-mise with a malformed WORKBENCH_MISE_VERSION: rc=${rc}, calls: $(tr '\n' ';' < "${CALLS}") output: ${out}"
fi

out="$(_run 'WORKBENCH_MISE_MIN_RELEASE_AGE_HOURS=abc install-mise')"; rc=$?
if [[ "${rc}" -ne 0 ]] && grep -q 'MIN_RELEASE_AGE_HOURS must be a whole number' <<<"${out}" && ! grep -q '^curl' "${CALLS}"; then
    ok "install-mise rejects a non-numeric WORKBENCH_MISE_MIN_RELEASE_AGE_HOURS before any request"
else
    fail "install-mise with a bad release age: rc=${rc}, calls: $(tr '\n' ';' < "${CALLS}") output: ${out}"
fi

out="$(_run 'WORKBENCH_MISE_ROUTE=bogus install-mise')"; rc=$?
if [[ "${rc}" -ne 0 ]] && grep -q 'WORKBENCH_MISE_ROUTE must be auto or release' <<<"${out}" && ! grep -q '^curl' "${CALLS}"; then
    ok "install-mise rejects an unknown WORKBENCH_MISE_ROUTE before any request"
else
    fail "install-mise with a bad route: rc=${rc}, calls: $(tr '\n' ';' < "${CALLS}") output: ${out}"
fi

# ── Picking a release from the fixture ──
# date is fixed at 2026-12-20T00:00:00Z, so the newest stable release
# (2026-12-19T21:19:08Z) is under three hours old.

_MISE_FIXED_DATE='date() { if [[ "$*" == "-u +%s" ]]; then echo 1797724800; else command date "$@"; fi; }'

out="$(_run "${_MISE_FIXED_DATE}"'
json="$(command cat "${FIXTURES}/mise-releases.json")"
_mise_pick_release "${json}" 0')"
if [[ "${out}" == "v2026.12.14" ]]; then
    ok "_mise_pick_release, age 0: the newest stable release, skipping a newer prerelease and draft"
else
    fail "_mise_pick_release, age 0: got '${out}'"
fi

out="$(_run "${_MISE_FIXED_DATE}"'
json="$(command cat "${FIXTURES}/mise-releases.json")"
_mise_pick_release "${json}" 24')"
if [[ "${out}" == "v2026.12.13" ]]; then
    ok "_mise_pick_release, age 24: skips a release under a day old"
else
    fail "_mise_pick_release, age 24: got '${out}'"
fi

out="$(_run "${_MISE_FIXED_DATE}"'
json="$(command cat "${FIXTURES}/mise-releases.json")"
_mise_pick_release "${json}" 100000')"
if [[ -z "${out}" ]]; then
    ok "_mise_pick_release, a huge age: prints nothing"
else
    fail "_mise_pick_release, a huge age: got '${out}'"
fi

out="$(_run '
date() { return 1; }
json="$(command cat "${FIXTURES}/mise-releases.json")"
_mise_pick_release "${json}" 24')"
if grep -q "can't read dates on this host" <<<"${out}" && grep -q '^v2026.12.14$' <<<"${out}"; then
    ok "_mise_pick_release: a host that can't read dates warns and ignores the delay"
else
    fail "_mise_pick_release without date support: ${out}"
fi

# ── Versions, platform, signed hash ──

out="$(_run '
printf "%s %s %s %s %s\n" \
    "$(_mise_version_cmp v2026.12.0 2026.12.0)" \
    "$(_mise_version_cmp 2026.12.9 2026.12.14)" \
    "$(_mise_version_cmp 2026.12.14 2026.12.9)" \
    "$(_mise_version_cmp 2026.9.1 2026.12.1)" \
    "$(_mise_version_cmp 2027.1.0 2026.12.99)"')"
if [[ "${out}" == "0 -1 1 -1 1" ]]; then
    ok "_mise_version_cmp compares field by field, numerically"
else
    fail "_mise_version_cmp: got '${out}', expected '0 -1 1 -1 1'"
fi

out="$(_run '
_mise_is_musl() { return 1; }
for combo in Linux/x86_64 Linux/aarch64 Linux/armv7l Mac/x86_64 Mac/arm64; do
    WORKBENCH_OS="${combo%/*}" WORKBENCH_ARCH="${combo#*/}" _mise_platform
done
_mise_is_musl() { return 0; }
WORKBENCH_OS=Linux WORKBENCH_ARCH=x86_64 _mise_platform
WORKBENCH_OS=Mac WORKBENCH_ARCH=arm64 _mise_platform')"
if [[ "$(tr '\n' ' ' <<<"${out}")" == "linux-x64 linux-arm64 linux-armv7 macos-x64 macos-arm64 linux-x64-musl macos-arm64 " ]]; then
    ok "_mise_platform maps OS and architecture, adding -musl on Linux only"
else
    fail "_mise_platform: got '$(tr '\n' ' ' <<<"${out}")'"
fi

out="$(_run 'WORKBENCH_OS=Linux WORKBENCH_ARCH=riscv64 _mise_platform')"; rc=$?
if [[ "${rc}" -ne 0 ]] && grep -q 'unsupported platform' <<<"${out}"; then
    ok "_mise_platform refuses an unsupported architecture"
else
    fail "_mise_platform on riscv64: rc=${rc} output: ${out}"
fi

printf '%s  ./%s\n%s  %s\n%s  *%s\n' \
    "$(printf 'a%.0s' {1..64})" "mise-v1-linux-x64.tar.gz" \
    "$(printf 'B%.0s' {1..64})" "mise-v1-macos-x64.tar.gz" \
    "$(printf 'c%.0s' {1..64})" "mise-v1-linux-arm64.tar.gz" > "${WORK}/plain-sums.txt"
out="$(_run '
printf "%s|%s|%s|%s\n" \
    "$(_mise_signed_hash "${WORK}/plain-sums.txt" mise-v1-linux-x64.tar.gz)" \
    "$(_mise_signed_hash "${WORK}/plain-sums.txt" mise-v1-macos-x64.tar.gz)" \
    "$(_mise_signed_hash "${WORK}/plain-sums.txt" mise-v1-linux-arm64.tar.gz)" \
    "$(_mise_signed_hash "${WORK}/plain-sums.txt" mise-v1-absent.tar.gz)"')"
if [[ "${out}" == "$(printf 'a%.0s' {1..64})|$(printf 'b%.0s' {1..64})|$(printf 'c%.0s' {1..64})|" ]]; then
    ok "_mise_signed_hash reads ./-prefixed, bare and *-prefixed names (lowercased), and nothing for an absent asset"
else
    fail "_mise_signed_hash: got '${out}'"
fi

# ── Signature checks, with throwaway keys ──

if command -v gpg &>/dev/null && command -v gpgv &>/dev/null; then
    GPGT="${WORK}/gpgtest"
    # A short path outside ${WORK}: gpg-agent's socket lives in the home
    # directory on macOS, and socket paths are limited to about 100 characters.
    GPG_HOME="$(mktemp -d /tmp/wbgpg.XXXXXX)"
    trap 'rm -rf "${WORK}" "${GPG_HOME}"' EXIT
    mkdir -p "${GPGT}"
    for _k in a b; do
        gpg --homedir "${GPG_HOME}" --batch --passphrase '' --quick-gen-key "mise test ${_k} <${_k}@example.invalid>" ed25519 sign never >/dev/null 2>&1
    done
    unset _k
    echo "DIAGPRE: $(ls "${GPG_HOME}" | head; gpg --homedir "${GPG_HOME}" --list-keys --with-colons 2>&1 | head -20)"
    KEY_A_FPR="$(gpg --homedir "${GPG_HOME}" --list-keys --with-colons "a@example.invalid" 2>/dev/null | awk -F: '/^fpr/ { print $10; exit }')"
    KEY_B_FPR="$(gpg --homedir "${GPG_HOME}" --list-keys --with-colons "b@example.invalid" 2>/dev/null | awk -F: '/^fpr/ { print $10; exit }')"
    gpg --homedir "${GPG_HOME}" --batch --armor --export "${KEY_A_FPR}" > "${GPGT}/key-a.asc" 2>/dev/null
    gpg --homedir "${GPG_HOME}" --batch --armor --export "${KEY_B_FPR}" > "${GPGT}/key-b.asc" 2>/dev/null

    # A small fake release: the archive, the sums that name it, and the sums
    # signed by key a (the pinned key) and by key b (some other key).
    mkdir -p "${GPGT}/rel/mise/bin" "${GPGT}/rel/mise/man/man1"
    printf '#!/bin/sh\necho "2026.12.14 linux-x64 (2026-12-19)"\n' > "${GPGT}/rel/mise/bin/mise"
    chmod 0755 "${GPGT}/rel/mise/bin/mise"
    echo '.TH MISE 1' > "${GPGT}/rel/mise/man/man1/mise.1"
    tar -czf "${GPGT}/mise-v2026.12.14-linux-x64.tar.gz" -C "${GPGT}/rel" mise
    if command -v sha256sum &>/dev/null; then
        ARCHIVE_SHA="$(sha256sum "${GPGT}/mise-v2026.12.14-linux-x64.tar.gz" | awk '{print $1}')"
    else
        ARCHIVE_SHA="$(shasum -a 256 "${GPGT}/mise-v2026.12.14-linux-x64.tar.gz" | awk '{print $1}')"
    fi
    printf '%s  ./mise-v2026.12.14-linux-x64.tar.gz\n%s  ./mise-v2026.12.14-linux-arm64.tar.gz\n' \
        "${ARCHIVE_SHA}" "$(printf 'e%.0s' {1..64})" > "${GPGT}/SHASUMS256.txt"
    gpg --homedir "${GPG_HOME}" --batch --local-user "${KEY_A_FPR}" --clearsign --output "${GPGT}/sums-a.asc" "${GPGT}/SHASUMS256.txt" 2>/dev/null
    gpg --homedir "${GPG_HOME}" --batch --local-user "${KEY_B_FPR}" --clearsign --output "${GPGT}/sums-b.asc" "${GPGT}/SHASUMS256.txt" 2>/dev/null
    # The signed body changed (a character added to its first line), signature
    # left as it was. Line 4 is the first line after the armor headers.
    echo "DIAG: $(ls -l "${GPGT}"; head -3 "${GPGT}/sums-a.asc"; gpg --homedir "${GPG_HOME}" --batch --dearmor --output "${GPGT}/k.gpg" "${GPGT}/key-a.asc" 2>&1; gpgv --homedir "${GPG_HOME}" --keyring "${GPGT}/k.gpg" --status-fd 1 --output "${GPGT}/o.txt" "${GPGT}/sums-a.asc" 2>&1; echo rc=$?)"
    echo "DIAG3: $(cd "${GPGT}" && gpg --dearmor --output k2.gpg key-a.asc 2>&1; rm -f o1.txt o2.txt o3.txt; gpgv --keyring ./k2.gpg --homedir "${GPG_HOME}" --output o1.txt sums-a.asc 2>&1; echo rc=$?; ls -l o1.txt; gpgv --keyring ./k2.gpg --homedir "${GPG_HOME}" --status-fd 1 --output o2.txt sums-a.asc 2>&1 | tail -3; ls -l o2.txt; gpg --homedir "${GPG_HOME}" --no-default-keyring --keyring ./k2.gpg --batch --output o3.txt --decrypt sums-a.asc 2>&1; ls -l o3.txt; gpgv --version | head -3)"
    sed '4s/^/0/' "${GPGT}/sums-a.asc" > "${GPGT}/sums-tampered.asc"
    printf '%s' "${KEY_A_FPR}" > "${GPGT}/fpr-a"
    # An archive whose mise reports another version than its release tag.
    mkdir -p "${GPGT}/wrong/mise/bin"
    printf '#!/bin/sh\necho "2026.1.1 linux-x64 (2026-01-01)"\n' > "${GPGT}/wrong/mise/bin/mise"
    chmod 0755 "${GPGT}/wrong/mise/bin/mise"
    tar -czf "${GPGT}/wrong.tar.gz" -C "${GPGT}/wrong" mise

    # Embedded key and pin as the installer sees them, redefined after sourcing.
    IFS= read -r -d '' _VERIFY_SETUP <<'EOF' || true
GPGT="${WORK}/gpgtest"
_mise_release_public_key() { command cat "${GPGT}/key-a.asc" "${EXTRA_KEY:-/dev/null}"; }
_MISE_RELEASE_KEY_FPR="$(command cat "${GPGT}/fpr-a")"
EOF

    out="$(_run "${_VERIFY_SETUP}"'
_mise_verify_sums "${GPGT}/sums-a.asc" "${WORK}/verified.txt"; echo "rc=$?"
command cat "${WORK}/verified.txt"')"
    if grep -q '^rc=0$' <<<"${out}" && grep -q "^${ARCHIVE_SHA}  ./mise-v2026.12.14-linux-x64.tar.gz$" <<<"${out}"; then
        ok "_mise_verify_sums: a good signature from the pinned key passes and yields the plain checksum lines"
    else
        fail "_mise_verify_sums with a good signature: ${out}"
    fi

    out="$(_run "${_VERIFY_SETUP}"'
rm -f "${WORK}/verified.txt"
_mise_verify_sums "${GPGT}/sums-tampered.asc" "${WORK}/verified.txt"; echo "rc=$?"
[[ -e "${WORK}/verified.txt" ]] && echo "OUTPUT PRESENT"')"
    if grep -q '^rc=1$' <<<"${out}" && grep -q 'failed signature verification' <<<"${out}" && ! grep -q 'OUTPUT PRESENT' <<<"${out}"; then
        ok "_mise_verify_sums: a tampered .asc fails and leaves no output file"
    else
        fail "_mise_verify_sums with a tampered .asc: ${out}"
    fi

    out="$(_run "${_VERIFY_SETUP}"'
EXTRA_KEY="${GPGT}/key-b.asc"
rm -f "${WORK}/verified.txt"
_mise_verify_sums "${GPGT}/sums-b.asc" "${WORK}/verified.txt"; echo "rc=$?"
[[ -e "${WORK}/verified.txt" ]] && echo "OUTPUT PRESENT"')"
    if grep -q '^rc=1$' <<<"${out}" && grep -q "not signed by mise's release key" <<<"${out}" && ! grep -q 'OUTPUT PRESENT' <<<"${out}"; then
        ok "_mise_verify_sums: a valid signature from a second, unpinned key is refused"
    else
        fail "_mise_verify_sums with an unpinned signer: ${out}"
    fi

    out="$(_run "${_VERIFY_SETUP}"'
rm -f "${WORK}/verified.txt"
_mise_verify_sums "${GPGT}/sums-b.asc" "${WORK}/verified.txt"; echo "rc=$?"')"
    if grep -q '^rc=1$' <<<"${out}" && grep -q 'failed signature verification' <<<"${out}"; then
        ok "_mise_verify_sums: a signature from a key that is not in the keyring is refused"
    else
        fail "_mise_verify_sums with an unknown signer: ${out}"
    fi

    out="$(_run "${_VERIFY_SETUP}"'
real_gpg="$(command -v gpg)"; mkdir -p "${WORK}/nogpgv"; ln -sf "${real_gpg}" "${WORK}/nogpgv/gpg"
PATH="${WORK}/nogpgv"
_mise_verify_sums "${GPGT}/sums-a.asc" "${WORK}/verified.txt"; echo "rc=$?"')"
    if grep -q '^rc=1$' <<<"${out}" && grep -q 'gpg and gpgv are required' <<<"${out}" && grep -q 'gnupg' <<<"${out}"; then
        ok "_mise_verify_sums: with gpgv missing it fails closed and names the gnupg package"
    else
        fail "_mise_verify_sums without gpgv: ${out}"
    fi

    # ── The release route, end to end, against the fake release ──

    printf '%s' '[{"tag_name": "v2026.12.14", "draft": false, "prerelease": false, "published_at": "2026-12-01T00:00:00Z"}]' > "${WORK}/mise-list.json"
    printf '%s' '{"assets": [{"name": "mise-v2026.12.14-linux-x64.tar.gz", "browser_download_url": "https://github.com/jdx/mise/releases/download/v2026.12.14/mise-v2026.12.14-linux-x64.tar.gz"}, {"name": "SHASUMS256.asc", "browser_download_url": "https://github.com/jdx/mise/releases/download/v2026.12.14/SHASUMS256.asc"}]}' > "${WORK}/mise-tag.json"

    IFS= read -r -d '' _E2E_STUBS <<'EOF' || true
export MISE_TEST_ASC="${GPGT}/sums-a.asc" MISE_TEST_ARCHIVE="${GPGT}/mise-v2026.12.14-linux-x64.tar.gz"
export WORKBENCH_OS=Linux WORKBENCH_ARCH=x86_64
_mise_is_musl() { return 1; }
curl() {
    echo "curl $*" >> "${CALLS}"
    case "$*" in
        *releases/tags/*) command cat "${WORK}/mise-tag.json" ;;
        *releases?per_page=20*) command cat "${WORK}/mise-list.json" ;;
        *) return 22 ;;
    esac
}
EOF
    _E2E_SETUP="${_MISE_CORE_STUBS}
${_VERIFY_SETUP}
${_E2E_STUBS}"

    rm -rf "${WORK}/home/.local"
    out="$(_run "${_E2E_SETUP}"'
install-mise; echo "rc=$?"
"${HOME}/.local/bin/mise" --version
ls "${HOME}/.local/share/man/man1/"')"
    if grep -q '^rc=0$' <<<"${out}" \
        && grep -q 'signature verified' <<<"${out}" \
        && grep -q '^2026.12.14 linux-x64' <<<"${out}" \
        && grep -q '^mise.1$' <<<"${out}" \
        && grep -q "^fetch https://github.com/jdx/mise/releases/download/v2026.12.14/mise-v2026.12.14-linux-x64.tar.gz ${ARCHIVE_SHA}$" "${CALLS}" \
        && [[ ! -e "${WORK}/home/.local/lib/mise/mise-self-update-instructions.toml" ]]; then
        ok "install-mise (release route): downloads, verifies against the signed hash, installs the binary and man page; unpinned, so no instructions file"
    else
        fail "install-mise end to end: ${out} calls: $(tr '\n' ';' < "${CALLS}")"
    fi

    out="$(_run "${_E2E_SETUP}"'
install-mise; echo "rc=$?"')"
    if grep -q '^rc=0$' <<<"${out}" && grep -q 'mise 2026.12.14 is already installed' <<<"${out}" && ! grep -q '^fetch ' "${CALLS}"; then
        ok "install-mise: the release that is installed is not downloaded again"
    else
        fail "install-mise rerun: ${out} calls: $(tr '\n' ';' < "${CALLS}")"
    fi

    out="$(_run "${_E2E_SETUP}"'
MISE_TEST_GH_DIGEST='"$(printf 'f%.0s' {1..64})"'
rm -f "${HOME}/.local/bin/mise"
install-mise; echo "rc=$?"')"
    if ! grep -q '^rc=0$' <<<"${out}" && grep -q "GitHub's digest and mise's signed checksum disagree" <<<"${out}" \
        && ! grep -q '^fetch ' "${CALLS}" && [[ ! -e "${WORK}/home/.local/bin/mise" ]]; then
        ok "install-mise: GitHub's digest disagreeing with the signed hash is refused before the archive download"
    else
        fail "install-mise with a disagreeing digest: ${out} calls: $(tr '\n' ';' < "${CALLS}")"
    fi

    out="$(_run "${_E2E_SETUP}"'
MISE_TEST_GH_DIGEST='"${ARCHIVE_SHA}"'
rm -f "${HOME}/.local/bin/mise"
install-mise; echo "rc=$?"')"
    if grep -q '^rc=0$' <<<"${out}" && grep -q '^fetch ' "${CALLS}"; then
        ok "install-mise: a GitHub digest that matches the signed hash is accepted"
    else
        fail "install-mise with a matching digest: ${out} calls: $(tr '\n' ';' < "${CALLS}")"
    fi

    # A binary that reports another version than its release is refused.
    out="$(_run "${_E2E_SETUP}"'
rm -f "${HOME}/.local/bin/mise"
MISE_TEST_ARCHIVE="${GPGT}/wrong.tar.gz"
install-mise; echo "rc=$?"')"
    if ! grep -q '^rc=0$' <<<"${out}" && grep -q "reports '2026.1.1', not 2026.12.14" <<<"${out}" && [[ ! -e "${WORK}/home/.local/bin/mise" ]]; then
        ok "install-mise: an archive whose binary reports another version is refused, nothing installed"
    else
        fail "install-mise with a wrong-version binary: ${out}"
    fi

    # A pin installs that release, and writes the instructions file next to it.
    rm -rf "${WORK}/home/.local"
    out="$(_run "${_E2E_SETUP}"'
WORKBENCH_MISE_VERSION=v2026.12.14 install-mise; echo "rc=$?"')"
    instructions="${WORK}/home/.local/lib/mise/mise-self-update-instructions.toml"
    if grep -q '^rc=0$' <<<"${out}" \
        && grep -q 'pinned to v2026.12.14 (mise-unpin to follow releases)' <<<"${out}" \
        && grep -q 'releases/tags/v2026.12.14' "${CALLS}" && ! grep -q 'per_page' "${CALLS}" \
        && [[ "$(head -1 "${instructions}")" == "# Managed by workbench-devtools (mise-pin). mise-unpin removes this file." ]] \
        && grep -q '^message = "mise is pinned to v2026.12.14 by workbench\.' "${instructions}"; then
        ok "install-mise with WORKBENCH_MISE_VERSION: installs that release without the release list, logs the pin, writes the instructions file"
    else
        fail "install-mise with a pin: ${out} calls: $(tr '\n' ';' < "${CALLS}")"
    fi

    # A pinned, already-installed run still converges the instructions file.
    rm -f "${instructions}"
    out="$(_run "${_E2E_SETUP}"'
WORKBENCH_MISE_VERSION=v2026.12.14 install-mise; echo "rc=$?"')"
    if grep -q '^rc=0$' <<<"${out}" && grep -q 'mise v2026.12.14 is installed and pinned' <<<"${out}" \
        && [[ -f "${instructions}" ]] && ! grep -q '^curl' "${CALLS}" && ! grep -q '^fetch ' "${CALLS}"; then
        ok "a pinned, already-installed run writes the instructions file without any request"
    else
        fail "pinned and installed: ${out} calls: $(tr '\n' ';' < "${CALLS}")"
    fi

    # An unpinned run removes the file workbench wrote, not one it didn't.
    out="$(_run "${_E2E_SETUP}"'
install-mise; echo "rc=$?"')"
    if grep -q '^rc=0$' <<<"${out}" && [[ ! -e "${instructions}" ]]; then
        ok "an unpinned run removes the instructions file workbench wrote"
    else
        fail "unpinned run left the instructions file: ${out}"
    fi

    # MISE_VERSION is a one-off: it installs, and is not a pin.
    rm -rf "${WORK}/home/.local"
    out="$(_run "${_E2E_SETUP}"'
MISE_VERSION=2026.12.14 install-mise; echo "rc=$?"')"
    if grep -q '^rc=0$' <<<"${out}" && [[ ! -e "${instructions}" ]] && grep -q 'installing v2026.12.14 (MISE_VERSION)' <<<"${out}"; then
        ok "MISE_VERSION installs one release and does not write the instructions file"
    else
        fail "MISE_VERSION one-off: ${out}"
    fi
else
    ok "skipped: gpg not available"
fi

# ── The instructions file helper ──

mkdir -p "${WORK}/home/.local/lib/mise"
instructions="${WORK}/home/.local/lib/mise/mise-self-update-instructions.toml"
rm -f "${instructions}"
_run '_mise_pin_sync_self_update v2026.12.0' >/dev/null
if [[ "$(head -1 "${instructions}")" == "# Managed by workbench-devtools (mise-pin). mise-unpin removes this file." ]] \
    && grep -q '^message = "mise is pinned to v2026.12.0 by workbench\. Run mise-unpin to follow releases, or mise-pin <version> to change the pin\.\\n"$' "${instructions}"; then
    ok "_mise_pin_sync_self_update <tag> writes the marker and the message"
else
    fail "_mise_pin_sync_self_update <tag>: $(command cat "${instructions}" 2>&1)"
fi

if command -v python3 &>/dev/null && python3 -c 'import tomllib' 2>/dev/null; then
    if python3 -c 'import sys, tomllib; d = tomllib.load(open(sys.argv[1], "rb")); assert d["message"].startswith("mise is pinned to v2026.12.0")' "${instructions}"; then
        ok "the instructions file is valid TOML, a leading comment included, with the message under 'message'"
    else
        fail "the instructions file does not parse as TOML"
    fi
else
    ok "skipped: no python3 with tomllib to parse the instructions file"
fi

_run '_mise_pin_sync_self_update ""' >/dev/null
if [[ ! -e "${instructions}" && ! -d "${WORK}/home/.local/lib/mise" ]]; then
    ok "_mise_pin_sync_self_update with no tag removes the file workbench wrote, and its empty folder"
else
    fail "_mise_pin_sync_self_update '' left: $(ls -A "${WORK}/home/.local/lib/mise" 2>&1)"
fi

mkdir -p "${WORK}/home/.local/lib/mise"
printf '# hand written\nmessage = "keep me"\n' > "${instructions}"
out="$(_run '_mise_pin_sync_self_update v2026.12.0; _mise_pin_sync_self_update ""')"
if grep -q 'message = "keep me"' "${instructions}" && ! grep -q 'mise-pin' "${instructions}" \
    && [[ "$(grep -c "wasn't written by workbench" <<<"${out}")" == "2" ]]; then
    ok "_mise_pin_sync_self_update leaves a file workbench didn't write, and warns"
else
    fail "_mise_pin_sync_self_update over a foreign file: $(command cat "${instructions}") output: ${out}"
fi
rm -rf "${WORK}/home/.local/lib"

mkdir -p "${WORK}/home/.local/lib/mise"
: > "${WORK}/home/.local/lib/mise/.disable-self-update"
out="$(_run '
log_debug() { echo "[DEBUG] $*"; }
_mise_pin_sync_self_update v2026.12.0')"
if grep -q '\[DEBUG\] mise: self-update is already off' <<<"${out}"; then
    ok "_mise_pin_sync_self_update notes, at debug level, a .disable-self-update marker that isn't workbench's"
else
    fail "_mise_pin_sync_self_update with a marker: ${out}"
fi
rm -rf "${WORK}/home/.local/lib"

# ── Routes ──

mkdir -p "${WORK}/home/.local/lib" "${WORK}/other" "${WORK}/brewbin"
printf '#!/bin/sh\necho "2026.1.0 linux-x64"\n' > "${WORK}/other/mise"
chmod 0755 "${WORK}/other/mise"
cp "${WORK}/other/mise" "${WORK}/brewbin/mise"
rm -rf "${WORK}/home/.local"

out="$(_run 'PATH="${WORK}/other:${PATH}"; install-mise; echo "rc=$?"')"
if grep -q '^rc=0$' <<<"${out}" && ! grep -qE '^(curl|brew|download|fetch) ' "${CALLS}" && grep -q "${WORK}/other/mise was not installed by workbench" <<<"${out}"; then
    ok "a mise outside ~/.local/bin that neither brew nor pacman owns: left alone, its path named, no download"
else
    fail "foreign mise on PATH: ${out} calls: $(tr '\n' ';' < "${CALLS}")"
fi

out="$(_run 'brew() { echo "brew $*" >> "${CALLS}"; return 0; }
WORKBENCH_OS=Mac WORKBENCH_ARCH=arm64 install-mise; echo "rc=$?"')"
if grep -q '^rc=0$' <<<"${out}" && grep -q '^brew install mise$' "${CALLS}"; then
    ok "macOS with brew and no mise: brew install mise"
else
    fail "macOS, brew, no mise: ${out} calls: $(tr '\n' ';' < "${CALLS}")"
fi

out="$(_run 'brew() { echo "brew $*" >> "${CALLS}"; return 0; }
WORKBENCH_OS=Mac WORKBENCH_ARCH=arm64 WORKBENCH_MISE_ROUTE=release install-mise; echo "rc=$?"')"
if ! grep -q '^brew' "${CALLS}" && grep -qF 'releases?per_page=20' "${CALLS}"; then
    ok "WORKBENCH_MISE_ROUTE=release on macOS with brew: the release route, no brew call"
else
    fail "WORKBENCH_MISE_ROUTE=release: ${out} calls: $(tr '\n' ';' < "${CALLS}")"
fi

out="$(_run 'WORKBENCH_OS=Linux WORKBENCH_DISTRO=arch install-mise; echo "rc=$?"')"
if grep -q '^pacman -S --needed --noconfirm mise$' "${CALLS}"; then
    ok "Arch with no mise: pacman -S --needed --noconfirm mise"
else
    fail "Arch, no mise: ${out} calls: $(tr '\n' ';' < "${CALLS}")"
fi

out="$(_run 'brew() { echo "brew $*" >> "${CALLS}"; return 0; }
PATH="${WORK}/brewbin:${PATH}"
WORKBENCH_OS=Mac WORKBENCH_ARCH=arm64 install-mise; echo "rc=$?"')"
if grep -q '^rc=0$' <<<"${out}" && grep -q '^brew upgrade mise$' "${CALLS}" && ! grep -q '^curl' "${CALLS}"; then
    ok "a brew-owned mise is upgraded by brew"
else
    fail "brew-owned mise: ${out} calls: $(tr '\n' ';' < "${CALLS}")"
fi

# ── Pins and routes ──

out="$(_run 'brew() { echo "brew $*" >> "${CALLS}"; return 0; }
WORKBENCH_OS=Mac WORKBENCH_ARCH=arm64 WORKBENCH_MISE_VERSION=v2026.12.0 install-mise; echo "rc=$?"')"
if ! grep -q '^brew' "${CALLS}" && grep -q '^curl .*releases/tags/v2026.12.0$' "${CALLS}"; then
    ok "WORKBENCH_MISE_VERSION on macOS with brew and no mise: the release route, no brew call"
else
    fail "pin on macOS with brew: ${out} calls: $(tr '\n' ';' < "${CALLS}")"
fi

out="$(_run 'brew() { echo "brew $*" >> "${CALLS}"; return 0; }
PATH="${WORK}/brewbin:${PATH}"
WORKBENCH_OS=Mac WORKBENCH_ARCH=arm64 WORKBENCH_MISE_VERSION=v2026.12.0 install-mise; echo "rc=$?"')"
if ! grep -q '^rc=0$' <<<"${out}" && grep -q 'brew uninstall mise' <<<"${out}" && grep -q "mise-pin 2026.12.0" <<<"${out}" \
    && ! grep -qE '^(curl|download|fetch|brew (install|upgrade)) ' "${CALLS}"; then
    ok "a pin with a brew-owned mise: refused with the switch instructions, nothing downloaded"
else
    fail "pin with a brew-owned mise: ${out} calls: $(tr '\n' ';' < "${CALLS}")"
fi

out="$(_run 'PATH="${WORK}/other:${PATH}"; WORKBENCH_MISE_VERSION=v2026.12.0 install-mise; echo "rc=$?"')"
if ! grep -q '^rc=0$' <<<"${out}" && ! grep -q '^curl' "${CALLS}"; then
    ok "a pin with a mise installed some other way: refused, nothing downloaded"
else
    fail "pin with a foreign mise: ${out} calls: $(tr '\n' ';' < "${CALLS}")"
fi

out="$(_run 'brew() { echo "brew $*" >> "${CALLS}"; return 0; }
PATH="${WORK}/brewbin:${PATH}"
WORKBENCH_OS=Mac WORKBENCH_ARCH=arm64 MISE_VERSION=v2026.11.0 install-mise; echo "rc=$?"')"
if grep -q '^rc=0$' <<<"${out}" && grep -q 'MISE_VERSION is ignored' <<<"${out}" && grep -q '^brew upgrade mise$' "${CALLS}"; then
    ok "MISE_VERSION alone with a brew-owned mise: brew upgrades, and the log says the version was ignored"
else
    fail "MISE_VERSION with brew: ${out} calls: $(tr '\n' ';' < "${CALLS}")"
fi

_run 'MISE_VERSION=v2026.11.0 WORKBENCH_MISE_VERSION=v2026.12.0 install-mise' >/dev/null
if grep -q '^curl .*releases/tags/v2026.11.0$' "${CALLS}" && ! grep -q 'v2026.12.0' "${CALLS}"; then
    ok "MISE_VERSION wins over WORKBENCH_MISE_VERSION"
else
    fail "MISE_VERSION precedence: calls: $(tr '\n' ';' < "${CALLS}")"
fi

# ── No fetch from mise's own hosts, no script into a shell ──

if grep -rvE '^[[:space:]]*#' "${REPO_ROOT}/shell/" | grep -qE 'mise\.run|mise\.jdx\.dev'; then
    fail "a file under shell/ names mise.run or mise.jdx.dev outside a comment"
else
    ok "nothing under shell/ names mise.run or mise.jdx.dev outside a comment"
fi

echo
echo "==============================="
echo "Total OK/FAIL checks: ${check_no}, failed: ${FAILED}"
echo "==============================="
[[ "${FAILED}" -eq 0 ]]
