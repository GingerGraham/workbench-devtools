#!/usr/bin/env bash
# tests/check-install-nvm-libs.sh — workbench-devtools
# Plain bash, numbered OK:/FAIL: checks, matching workbench-core's
# tests/check-*.sh convention (no framework).
#
# nvm installs the official Node.js binary without running it. On a minimal
# image (Fedora's WSL image, fedora:latest, debian:stable, ubuntu:latest) that
# binary can't start for want of libatomic.so.1, and nvm says nothing.
# install-nvm now runs the Node it set up; when the only fault is a missing
# shared library it installs the package that provides it and runs Node again
# (_nvm_ensure_node_runs). Anything else is reported with the loader's own
# message and the install returns 1.
#
# Everything runs against stub binaries on a private PATH: a stub `node` that
# prints the dynamic-loader error until the library's marker file exists, and
# stub dnf/apt-get/zypper/pacman that log their arguments and create the
# marker. Nothing real is installed and no root is needed.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
INSTALLERS="${REPO_ROOT}/shell/installers.sh"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/devtools-nvm-libs.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

BASH_BIN="$(command -v bash)"
BIN="${WORK}/bin"
mkdir -p "${BIN}"

# The few real tools the code under test needs. Nothing else is on PATH, so a
# real dnf, apt-get or node on the machine running this can't be reached.
# Looked up in the system directories, not with `command -v`, so a wrapper
# earlier on the caller's PATH isn't what gets linked.
for _tool in bash env sed head grep mkdir rm mktemp cat tr dirname basename touch; do
    for _dir in /usr/bin /bin; do
        if [[ -x "${_dir}/${_tool}" ]]; then
            ln -s "${_dir}/${_tool}" "${BIN}/${_tool}"
            break
        fi
    done
done
unset _tool _dir

# A Node that starts only once every library listed in ${STATE}/needs has a
# marker in ${STATE}/installed. NODE_FAIL_TEXT overrides that with a fixed
# failure (a crash, say) that no package can fix.
cat > "${BIN}/node-stub" <<EOF
#!${BASH_BIN}
if [[ "\$1" == "--version" ]]; then
    if [[ -n "\${NODE_FAIL_TEXT:-}" ]]; then
        echo "\${NODE_FAIL_TEXT}" >&2
        exit 139
    fi
    while read -r lib; do
        [[ -z "\${lib}" ]] && continue
        if [[ ! -e "\${STATE}/installed/\${lib}" ]]; then
            echo "\$0: error while loading shared libraries: \${lib}: cannot open shared object file: No such file or directory" >&2
            exit 127
        fi
    done < "\${STATE}/needs"
    echo v99.0.0
    exit 0
fi
exit 0
EOF
chmod +x "${BIN}/node-stub"
# Deliberately not linked as ${BIN}/node: a `node` on PATH would look like a
# manually-installed system Node to install-nvm. Tests call node-stub by path.

cat > "${BIN}/npm-stub" <<EOF
#!${BASH_BIN}
echo 10.0.0
EOF
chmod +x "${BIN}/npm-stub"

# Stub package managers: log "<name> <args>", then create the marker for each
# library the named package provides. PKG_NOOP=1 makes the install succeed
# without providing anything (the "still broken" case).
for _pm in dnf yum apt-get zypper pacman; do
    cat > "${BIN}/${_pm}" <<EOF
#!${BASH_BIN}
echo "${_pm} \$*" >> "\${STATE}/pm.log"
[[ -n "\${PKG_NOOP:-}" ]] && exit 0
for arg in "\$@"; do
    case "\${arg}" in
        libatomic|libatomic1) touch "\${STATE}/installed/libatomic.so.1" ;;
        libstdc++|libstdc++6) touch "\${STATE}/installed/libstdc++.so.6" ;;
    esac
done
exit 0
EOF
    chmod +x "${BIN}/${_pm}"
done
unset _pm

# Elevation prefix: records that it ran, then runs the command it was given.
cat > "${BIN}/elevate" <<EOF
#!${BASH_BIN}
echo "elevated" >> "\${STATE}/pm.log"
exec "\$@"
EOF
chmod +x "${BIN}/elevate"

# id -u: a regular user unless FAKE_UID says otherwise.
cat > "${BIN}/id" <<EOF
#!${BASH_BIN}
[[ "\$1" == "-u" ]] && echo "\${FAKE_UID:-1000}"
exit 0
EOF
chmod +x "${BIN}/id"

# curl is only probed for (command -v curl) and used to look up nvm's latest
# release; an empty answer sends install-nvm to its pinned version.
printf '#!%s\nexit 0\n' "${BASH_BIN}" > "${BIN}/curl"
chmod +x "${BIN}/curl"

# _bin_without <name> — a copy of ${BIN} with no <name>; prints its path.
# For a host that only has yum, or an apt-get that fails.
_bin_without() {
    local dir entry
    dir="$(mktemp -d "${WORK}/bin-without.XXXXXX")"
    for entry in "${BIN}"/*; do
        [[ "$(basename "${entry}")" == "$1" ]] && continue
        ln -s "${entry}" "${dir}/$(basename "${entry}")"
    done
    echo "${dir}"
}

# ── per-case state ───────────────────────────────────────────────────────────
STATE=""
C_HOME=""
C_PATH="" C_DISTRO="" C_UID="" C_NODE_FAIL="" C_PKG_NOOP="" C_ELEV_FAIL="" C_CURRENT="" C_WHICH_EMPTY=""

# _new_case <distro> [<soname>...]
# A fresh state directory; the Node needs the listed libraries, in that order.
_new_case() {
    C_DISTRO="$1"; shift
    C_PATH="" C_UID="" C_NODE_FAIL="" C_PKG_NOOP="" C_ELEV_FAIL="" C_CURRENT="" C_WHICH_EMPTY=""
    STATE="$(mktemp -d "${WORK}/state.XXXXXX")"
    mkdir -p "${STATE}/installed"
    : > "${STATE}/needs"
    local lib
    for lib in "$@"; do echo "${lib}" >> "${STATE}/needs"; done
}

# _run_snippet <snippet> — runs it with the stubs, prints its output (logs
# included), returns its status. WORKBENCH_DISTRO and friends come from C_*.
_run_snippet() {
    # shellcheck disable=SC2016 # expanded by the inner shell, not here
    env -i PATH="${C_PATH:-${BIN}}" HOME="${C_HOME:-${WORK}/home}" STATE="${STATE}" BIN="${BIN}" \
        WORKBENCH_DISTRO="${C_DISTRO}" WORKBENCH_OS=Linux \
        FAKE_UID="${C_UID}" NODE_FAIL_TEXT="${C_NODE_FAIL}" PKG_NOOP="${C_PKG_NOOP}" \
        ELEV_FAIL="${C_ELEV_FAIL}" FAKE_CURRENT="${C_CURRENT}" WHICH_EMPTY="${C_WHICH_EMPTY}" \
        INSTALLERS="${INSTALLERS}" SNIPPET="$1" \
        "${BASH_BIN}" -c '
            log_info()  { echo "[INFO] $*"; }
            log_warn()  { echo "[WARN] $*"; }
            log_error() { echo "[ERROR] $*"; }
            log_debug() { :; }
            get-elevation-command() {
                if [[ -n "${ELEV_FAIL}" ]]; then
                    echo "[ERROR] No privilege elevation mechanism available" >&2
                    return 1
                fi
                echo "${BIN}/elevate"
            }
            source "${INSTALLERS}"
            eval "${SNIPPET}"
        ' 2>&1
}

# _ensure <node-binary> — _nvm_ensure_node_runs against the stub Node.
_ensure() { _run_snippet "_nvm_ensure_node_runs '$1'"; }

# _pm_log — what the stub package managers recorded, or nothing.
_pm_log() { [[ -f "${STATE}/pm.log" ]] && cat "${STATE}/pm.log"; return 0; }
_pm_lines() { _pm_log | grep -c .; }
_pm_has()  { _pm_log | grep -Fxq -- "$1"; }

# ── 1. Node starts first time ────────────────────────────────────────────────
_new_case rhel
out="$(_ensure "${BIN}/node-stub")"; rc=$?
if [[ "${rc}" -eq 0 && "$(_pm_lines)" -eq 0 ]]; then
    ok "node starts first time: returns 0, no package manager is called"
else
    fail "node starts first time: rc=${rc}, package manager log: $(_pm_log), output: ${out}"
fi

# ── 2. rhel, libatomic missing ───────────────────────────────────────────────
_new_case rhel libatomic.so.1
out="$(_ensure "${BIN}/node-stub")"; rc=$?
if [[ "${rc}" -eq 0 ]] && _pm_has "dnf install -y libatomic" && [[ "$(_pm_lines)" -eq 2 ]]; then
    ok "rhel, libatomic.so.1 missing: dnf install -y libatomic (elevated), then node starts"
else
    fail "rhel, libatomic.so.1 missing: rc=${rc}, package manager log: $(_pm_log), output: ${out}"
fi
if [[ "${out}" == *"libatomic.so.1 (package: libatomic)"* ]]; then
    ok "rhel: the install says which library and which package"
else
    fail "rhel: expected the library and package named in the output, got: ${out}"
fi

# ── 3. The other distro families ─────────────────────────────────────────────
# <distro>|<the exact package-manager line>
for spec in \
    "debian|apt-get install -y libatomic1" \
    "suse|zypper --non-interactive install libatomic1" \
    "arch|pacman -S --needed --noconfirm libatomic"; do
    distro="${spec%%|*}"
    want="${spec#*|}"
    _new_case "${distro}" libatomic.so.1
    out="$(_ensure "${BIN}/node-stub")"; rc=$?
    if [[ "${rc}" -eq 0 ]] && _pm_has "${want}"; then
        ok "${distro}, libatomic.so.1 missing: ${want}, then node starts"
    else
        fail "${distro}, libatomic.so.1 missing: rc=${rc}, package manager log: $(_pm_log), output: ${out}"
    fi
done

# apt-get refreshes its package lists first, as the install would otherwise
# fail on a fresh image with no lists.
_new_case debian libatomic.so.1
_ensure "${BIN}/node-stub" >/dev/null
if _pm_has "apt-get update"; then
    ok "debian: apt-get update runs before the install"
else
    fail "debian: expected apt-get update, package manager log: $(_pm_log)"
fi

# …and only once, however many libraries turn out to be missing.
_new_case debian libatomic.so.1 libstdc++.so.6
out="$(_ensure "${BIN}/node-stub")"; rc=$?
updates="$(_pm_log | grep -Fxc "apt-get update")"
if [[ "${rc}" -eq 0 && "${updates}" -eq 1 ]] \
   && _pm_has "apt-get install -y libatomic1" && _pm_has "apt-get install -y libstdc++6"; then
    ok "debian, two libraries missing: both installed, apt-get update ran once"
else
    fail "debian, two libraries: rc=${rc}, updates=${updates}, package manager log: $(_pm_log), output: ${out}"
fi

# A package install that changes nothing retries three times; still one update.
_new_case debian libatomic.so.1
C_PKG_NOOP=1
_ensure "${BIN}/node-stub" >/dev/null
updates="$(_pm_log | grep -Fxc "apt-get update")"
if [[ "${updates}" -eq 1 ]]; then
    ok "debian, install changes nothing: three install attempts, apt-get update ran once"
else
    fail "debian, repeated installs: expected one apt-get update, got ${updates}: $(_pm_log)"
fi

# A failed apt-get update stops before any install and says so.
_new_case debian libatomic.so.1
C_PATH="$(_bin_without apt-get)"
cat > "${C_PATH}/apt-get" <<EOF
#!${BASH_BIN}
echo "apt-get \$*" >> "\${STATE}/pm.log"
[[ "\$1" == "update" ]] && exit 100
exit 0
EOF
chmod +x "${C_PATH}/apt-get"
out="$(_ensure "${BIN}/node-stub")"; rc=$?
if [[ "${rc}" -eq 1 ]] && ! _pm_has "apt-get install -y libatomic1" && [[ "${out}" == *"Install it yourself"* ]]; then
    ok "debian, apt-get update fails: no install attempted, returns 1, tells the user to install it"
else
    fail "debian, update fails: rc=${rc}, package manager log: $(_pm_log), output: ${out}"
fi

# rhel with no dnf on the host falls back to yum, as _jq-install-rhel does.
_new_case rhel libatomic.so.1
C_PATH="$(_bin_without dnf)"
out="$(_ensure "${BIN}/node-stub")"; rc=$?
if [[ "${rc}" -eq 0 ]] && _pm_has "yum install -y libatomic" && ! _pm_has "dnf install -y libatomic"; then
    ok "rhel, no dnf on the host: yum install -y libatomic, then node starts"
else
    fail "rhel, no dnf: rc=${rc}, package manager log: $(_pm_log), output: ${out}"
fi

# With both present, dnf wins.
_new_case rhel libatomic.so.1
out="$(_ensure "${BIN}/node-stub")"; rc=$?
if [[ "${rc}" -eq 0 ]] && _pm_has "dnf install -y libatomic" && ! _pm_has "yum install -y libatomic"; then
    ok "rhel, dnf and yum both present: dnf is used"
else
    fail "rhel, both present: rc=${rc}, package manager log: $(_pm_log), output: ${out}"
fi

# libstdc++ names on each family.
for spec in \
    "rhel|dnf install -y libstdc++" \
    "debian|apt-get install -y libstdc++6" \
    "suse|zypper --non-interactive install libstdc++6" \
    "arch|pacman -S --needed --noconfirm libstdc++"; do
    distro="${spec%%|*}"
    want="${spec#*|}"
    _new_case "${distro}" libstdc++.so.6
    out="$(_ensure "${BIN}/node-stub")"; rc=$?
    if [[ "${rc}" -eq 0 ]] && _pm_has "${want}"; then
        ok "${distro}, libstdc++.so.6 missing: ${want}, then node starts"
    else
        fail "${distro}, libstdc++.so.6 missing: rc=${rc}, package manager log: $(_pm_log), output: ${out}"
    fi
done

# ── 4. Two libraries missing in turn ─────────────────────────────────────────
_new_case rhel libatomic.so.1 libstdc++.so.6
out="$(_ensure "${BIN}/node-stub")"; rc=$?
if [[ "${rc}" -eq 0 ]] && _pm_has "dnf install -y libatomic" && _pm_has "dnf install -y libstdc++"; then
    ok "two libraries missing in turn: both installed, node starts"
else
    fail "two libraries missing in turn: rc=${rc}, package manager log: $(_pm_log), output: ${out}"
fi

# ── 5. A soname workbench has no package for ─────────────────────────────────
_new_case rhel libfoo.so.9
out="$(_ensure "${BIN}/node-stub")"; rc=$?
if [[ "${rc}" -eq 1 && "$(_pm_lines)" -eq 0 \
      && "${out}" == *"no package name"* \
      && "${out}" == *"libfoo.so.9: cannot open shared object file"* ]]; then
    ok "unmapped soname: nothing installed, returns 1, error carries the loader's own message"
else
    fail "unmapped soname: rc=${rc}, package manager log: $(_pm_log), output: ${out}"
fi

# ── 6. A failure that isn't a loader error ───────────────────────────────────
_new_case rhel
C_NODE_FAIL="Segmentation fault"
out="$(_ensure "${BIN}/node-stub")"; rc=$?
if [[ "${rc}" -eq 1 && "$(_pm_lines)" -eq 0 && "${out}" == *"Segmentation fault"* ]]; then
    ok "node crashes (not a loader error): nothing installed, returns 1, message shown"
else
    fail "node crashes: rc=${rc}, package manager log: $(_pm_log), output: ${out}"
fi

# ── 7. Install "succeeds" but node still fails: bounded ──────────────────────
_new_case rhel libatomic.so.1
C_PKG_NOOP=1
out="$(_ensure "${BIN}/node-stub")"; rc=$?
installs="$(_pm_log | grep -Fxc "dnf install -y libatomic")"
if [[ "${rc}" -eq 1 && "${installs}" -eq 3 && "${out}" == *"still does not start"* ]]; then
    ok "install changes nothing: stops after three installs, returns 1, no loop"
else
    fail "install changes nothing: rc=${rc}, installs=${installs}, output: ${out}"
fi

# ── 8. Not root and no elevation available ───────────────────────────────────
_new_case rhel libatomic.so.1
C_ELEV_FAIL=1
out="$(_ensure "${BIN}/node-stub")"; rc=$?
if [[ "${rc}" -eq 1 && "$(_pm_lines)" -eq 0 && "${out}" == *"Install it yourself"* ]]; then
    ok "no elevation: no package manager is called, returns 1, tells the user to install it"
else
    fail "no elevation: rc=${rc}, package manager log: $(_pm_log), output: ${out}"
fi

# ── 9. Root: no elevation prefix ─────────────────────────────────────────────
_new_case rhel libatomic.so.1
C_UID=0
out="$(_ensure "${BIN}/node-stub")"; rc=$?
if [[ "${rc}" -eq 0 ]] && _pm_has "dnf install -y libatomic" && ! _pm_has "elevated"; then
    ok "root: the package manager runs with no elevation prefix"
else
    fail "root: rc=${rc}, package manager log: $(_pm_log), output: ${out}"
fi

# …and as a regular user it does go through the elevation helper.
_new_case rhel libatomic.so.1
out="$(_ensure "${BIN}/node-stub")"; rc=$?
if [[ "${rc}" -eq 0 ]] && _pm_has "elevated"; then
    ok "regular user: the package manager runs through the elevation helper"
else
    fail "regular user: rc=${rc}, package manager log: $(_pm_log), output: ${out}"
fi

# ── 10. A host with no distro family (macOS, an unlisted distro) ─────────────
_new_case unknown libatomic.so.1
out="$(_ensure "${BIN}/node-stub")"; rc=$?
if [[ "${rc}" -eq 1 && "$(_pm_lines)" -eq 0 && "${out}" == *"no package name"* ]]; then
    ok "WORKBENCH_DISTRO=unknown: returns 1 with the 'no package name' message, nothing installed"
else
    fail "WORKBENCH_DISTRO=unknown: rc=${rc}, package manager log: $(_pm_log), output: ${out}"
fi

# ── 11. _nvm_missing_soname ──────────────────────────────────────────────────
_new_case rhel
out="$(_run_snippet '_nvm_missing_soname "node: error while loading shared libraries: libatomic.so.1: cannot open shared object file: No such file or directory"')"
if [[ "${out}" == "libatomic.so.1" ]]; then
    ok "_nvm_missing_soname: the real Fedora message gives libatomic.so.1"
else
    fail "_nvm_missing_soname: expected libatomic.so.1, got: '${out}'"
fi

out="$(_run_snippet '_nvm_missing_soname "Segmentation fault"')"
if [[ -z "${out}" ]]; then
    ok "_nvm_missing_soname: prints nothing for unrelated text"
else
    fail "_nvm_missing_soname: expected nothing, got: '${out}'"
fi

out="$(_run_snippet '_nvm_missing_soname "/root/.nvm/versions/node/v26.14.0/bin/node: error while loading shared libraries: libstdc++.so.6: cannot open shared object file: No such file or directory"')"
if [[ "${out}" == "libstdc++.so.6" ]]; then
    ok "_nvm_missing_soname: a message led by a full path, and a soname with '+', still parses"
else
    fail "_nvm_missing_soname: expected libstdc++.so.6, got: '${out}'"
fi

# ── install-nvm end to end, against a fake nvm ───────────────────────────────
# A fake nvm.sh whose `nvm` function does just what install-nvm drives, over
# a pre-built Node tree whose node/npm are the stubs above.
_prepare_fake_nvm() {
    C_HOME="$(mktemp -d "${WORK}/home.XXXXXX")"
    local nvm_dir="${C_HOME}/.nvm"
    mkdir -p "${nvm_dir}/versions/node/v1.0.0/bin"
    ln -s "${BIN}/node-stub" "${nvm_dir}/versions/node/v1.0.0/bin/node"
    ln -s "${BIN}/npm-stub" "${nvm_dir}/versions/node/v1.0.0/bin/npm"
    # Sourcing the real nvm.sh puts the default Node on PATH, so the fake
    # does too whenever a Node is "current".
    cat > "${nvm_dir}/nvm.sh" <<'EOF'
case "${FAKE_CURRENT:-none}" in
    none) ;;
    *) PATH="${NVM_DIR}/versions/node/v1.0.0/bin:${PATH}" ;;
esac
nvm() {
    case "$1" in
        current) echo "${FAKE_CURRENT:-none}" ;;
        install|alias) return 0 ;;
        use) PATH="${NVM_DIR}/versions/node/v1.0.0/bin:${PATH}" ;;
        which) [[ -n "${WHICH_EMPTY}" ]] || echo "${NVM_DIR}/versions/node/v1.0.0/bin/node" ;;
    esac
}
EOF
}

# _install_nvm — runs install-nvm with its download and nvm's own installer
# stubbed (the pre-built nvm.sh stays).
_install_nvm() {
    _prepare_fake_nvm
    # shellcheck disable=SC2016 # expanded by the inner shell, not here
    _run_snippet '
        _download_file_robust() { printf "exit 0\n" > "$2"; }
        install-nvm
    '
}

# Fresh install on a host missing libatomic: repaired, and the final line has
# real versions in it.
_new_case rhel libatomic.so.1
out="$(_install_nvm)"; rc=$?
if [[ "${rc}" -eq 0 ]] && _pm_has "dnf install -y libatomic" \
   && [[ "${out}" == *"nvm ready — node v99.0.0, npm 10.0.0"* ]]; then
    ok "install-nvm: fresh install on a host missing libatomic installs it, ends with real versions"
else
    fail "install-nvm fresh: rc=${rc}, package manager log: $(_pm_log), output: ${out}"
fi

# Rerun on a host already broken by an earlier install: nvm reports no usable
# current Node (it runs `node -v` to find out), install-nvm takes the install
# branch, and the check repairs it. This is `wb tools upgrade nvm`.
_new_case rhel libatomic.so.1
C_CURRENT=none
out="$(_install_nvm)"; rc=$?
if [[ "${rc}" -eq 0 ]] && _pm_has "dnf install -y libatomic" && [[ "${out}" == *"nvm ready — node v99.0.0"* ]]; then
    ok "install-nvm rerun on an already-broken host: repaired with no other step"
else
    fail "install-nvm rerun, broken host: rc=${rc}, package manager log: $(_pm_log), output: ${out}"
fi

# Rerun on a healthy host that nvm already manages: the check runs, installs nothing.
_new_case rhel
C_CURRENT=v1.0.0
out="$(_install_nvm)"; rc=$?
if [[ "${rc}" -eq 0 && "$(_pm_lines)" -eq 0 \
      && "${out}" == *"keeping it as the active version"* \
      && "${out}" == *"nvm ready — node v99.0.0, npm 10.0.0"* ]]; then
    ok "install-nvm rerun on a healthy host: Node checked, nothing installed"
else
    fail "install-nvm rerun, healthy host: rc=${rc}, package manager log: $(_pm_log), output: ${out}"
fi

# A Node that fails for another reason: install-nvm fails and never prints a
# "nvm ready" line, empty version or otherwise.
_new_case rhel
C_NODE_FAIL="Segmentation fault"
out="$(_install_nvm)"; rc=$?
if [[ "${rc}" -eq 1 && "${out}" != *"nvm ready"* && "${out}" == *"Segmentation fault"* ]]; then
    ok "install-nvm: Node fails for another reason: returns 1, no 'nvm ready' line"
else
    fail "install-nvm broken Node: rc=${rc}, output: ${out}"
fi

# nvm can't say where its Node is: stop, rather than carry on unchecked.
_new_case rhel
C_WHICH_EMPTY=1
out="$(_install_nvm)"; rc=$?
if [[ "${rc}" -eq 1 && "${out}" != *"nvm ready"* && "${out}" == *"cannot find the Node binary"* ]]; then
    ok "install-nvm: no Node binary to check: returns 1 and says so"
else
    fail "install-nvm no binary: rc=${rc}, output: ${out}"
fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
