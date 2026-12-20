#!/usr/bin/env bash
# shell/installers.sh — workbench-devtools
# install-nvm, install-edit, install-jq, install-uv, install-mise, install-snapd, run by
# `wb tools install|upgrade <name>`. (list-edit-releases lives in
# shell/devtools.sh instead — register.shell content, not register.installers, since `wb tools` only
# sources this file transiently to invoke one install-<name> function; that
# one is a read-only helper meant to be called directly from an interactive
# shell.)
#
# Installers take no positional arguments (workbench-core
# docs/decisions-log.md D102). Pin a Microsoft Edit release with
# EDIT_VERSION: `EDIT_VERSION=v2.0.0 wb tools install edit`. mise has two
# forms: MISE_VERSION for one install, and the standing pin `mise-pin` writes
# (WORKBENCH_MISE_VERSION).
#
# Ported from workbench-precursor's lazy/installers-dev.sh,
# lazy/installers-python.sh, and lazy/installers-system.sh (snapd slice —
# flatpak went to workbench-desktop, per the module map).
#
# WORKBENCH_OS/WORKBENCH_DISTRO/WORKBENCH_ARCH are workbench-core Core API
# platform facts (contracts/core-api.md), replacing the precursor's
# DOTFILES_OS/DOTFILES_DISTRO. _download_file_robust/get-elevation-command/
# detect-package-manager/_str_lower/_read_prompt come from workbench-core's
# Core API (lib/core/installers-common.sh), as does _wb_gh_release_asset_url
# (Core API 1.8, workbench-core docs/decisions-log.md D90), which replaced
# this module's own private copy.
#
# _restore_managed_shell_files (called at the end of the precursor's
# install-nvm, to reset installer-injected PATH lines in git-tracked rc
# files so the sync timer wasn't blocked) is dropped throughout: unlike the
# precursor, workbench-core's rc files are plain stubs written once by
# `wb install`/`wb apply`, not live symlinks into a git working tree, so
# there is nothing to restore.

# _devtools_brew_missing — the stop message for a macOS install
# that needs Homebrew. `wb tools install brew` comes from workbench-distro
# (workbench-core D134), so it is named only on a host that has it; anywhere
# else the message links Homebrew. workbench_tools_lookup is core's own tool
# registry lookup, and is absent when this file is sourced outside `wb tools`.
_devtools_brew_missing() {
    if command -v workbench_tools_lookup &>/dev/null && workbench_tools_lookup brew &>/dev/null; then
        log_error "brew is required on macOS. Install it with: wb tools install brew"
    else
        log_error "brew is required on macOS. Install Homebrew from https://brew.sh, then run this again."
    fi
}

# ── nvm install ──────────────────────────────────────────────────────────────

_nvm_latest_version() {
    curl -fsS https://api.github.com/repos/nvm-sh/nvm/releases/latest \
        | grep '"tag_name":' \
        | sed -E 's/.*"tag_name": *"([^"]+)".*/\1/' \
        | head -1
}

# Detect a manually-installed system Node and, interactively, offer to remove
# it so nvm becomes the sole manager. No-op for nvm-managed or
# non-interactive cases.
_nvm_handle_system_node() {
    local node_path npm_path
    node_path="$(command -v node 2>/dev/null)"
    npm_path="$(command -v npm 2>/dev/null)"

    # Only act on a real on-disk binary (skip nvm stub *functions* and nvm paths).
    [[ "${node_path}" == */* && -x "${node_path}" ]] || return 0
    case "${node_path}" in
        *"/.nvm/"*|"${NVM_DIR:-/nonexistent}/"*) return 0 ;;
    esac

    log_warn "A manually-installed Node.js was found:"
    log_warn "  node: ${node_path}"
    [[ -n "${npm_path}" ]] && log_warn "  npm:  ${npm_path}"
    log_warn "nvm works best as the sole Node.js manager; a system Node on PATH can shadow"
    log_warn "nvm's versions in non-login contexts."

    if [[ ! -e /dev/tty ]]; then
        log_info "Non-interactive shell — leaving the system Node in place."
        return 0
    fi

    local reply
    _read_prompt "Remove the system Node.js/npm via the package manager and use nvm instead? [y/N]: " reply
    case "$(_str_lower "${reply}")" in
        y|yes) ;;
        *) log_info "Keeping the system Node.js. nvm will install alongside it."; return 0 ;;
    esac

    [[ -z "${PACKAGE_MANAGER:-}" ]] && { detect-package-manager || return 0; }
    local elevation_cmd
    elevation_cmd="$(get-elevation-command)" || { log_warn "No elevation available — cannot remove system Node."; return 0; }
    log_warn "Removing system nodejs/npm — this may also remove packages that depend on them."
    case "${PACKAGE_MANAGER}" in
        dnf)    ${elevation_cmd} dnf remove -y nodejs npm ;;
        yum)    ${elevation_cmd} yum remove -y nodejs npm ;;
        apt)    ${elevation_cmd} apt-get remove -y nodejs npm ;;
        zypper) ${elevation_cmd} zypper remove -y nodejs npm ;;
        pacman) ${elevation_cmd} pacman -Rs --noconfirm nodejs npm ;;
        brew)   brew uninstall node 2>/dev/null || true ;;
        *) log_warn "Unknown package manager — remove Node.js manually if desired." ;;
    esac
}

# The nvm directory: NVM_DIR when set, else ${XDG_CONFIG_HOME}/nvm if
# XDG_CONFIG_HOME is set and that directory exists (where nvm's own
# installer puts it), else ~/.nvm. `wb` runs as a subprocess of the user's
# shell, so it only sees NVM_DIR if the rc file *exported* it — an rc file
# that sets it without `export`, or a non-interactive caller (cron, ssh
# command, the sync timer), leaves it unset here.
_nvm_dir() {
    if [[ -n "${NVM_DIR:-}" ]]; then
        printf '%s' "${NVM_DIR}"
    elif [[ -n "${XDG_CONFIG_HOME:-}" && -d "${XDG_CONFIG_HOME}/nvm" ]]; then
        printf '%s' "${XDG_CONFIG_HOME}/nvm"
    else
        printf '%s' "${HOME}/.nvm"
    fi
}

# _nvm_missing_soname <node-output>
# Prints the library name from a dynamic-loader error, or nothing when the
# output isn't one. e.g. "node: error while loading shared libraries:
# libatomic.so.1: cannot open shared object file: ..." -> libatomic.so.1
_nvm_missing_soname() {
    printf '%s\n' "$1" \
        | sed -n 's/.*error while loading shared libraries: \([^:]*\):.*/\1/p' \
        | head -1
}

# _nvm_runtime_lib_package <soname>
# The package that provides <soname> on this host's distro family, or nothing
# when workbench doesn't know one. The official Node.js binaries nvm downloads
# link libatomic (absent from Fedora's WSL image, from fedora:latest, from
# debian:stable and ubuntu:latest, and from minimal images generally) and
# libstdc++. On Arch, GCC 16 split gcc-libs into per-library packages, so the
# package that owns each library is named for it.
_nvm_runtime_lib_package() {
    case "${WORKBENCH_DISTRO:-unknown}:$1" in
        rhel:libatomic.so.1)    echo libatomic ;;
        debian:libatomic.so.1)  echo libatomic1 ;;
        suse:libatomic.so.1)    echo libatomic1 ;;
        arch:libatomic.so.1)    echo libatomic ;;
        rhel:libstdc++.so.6)    echo libstdc++ ;;
        debian:libstdc++.so.6)  echo libstdc++6 ;;
        suse:libstdc++.so.6)    echo libstdc++6 ;;
        arch:libstdc++.so.6)    echo libstdc++ ;;
        *) ;;
    esac
}

# _nvm_install_runtime_pkg <package> [<refresh-index>]
# Core has no "install this distro package" helper (Core API: only
# detect-package-manager and get-elevation-command), so this is a private
# one, keyed on WORKBENCH_DISTRO like _nvm_runtime_lib_package. Pass 0 as
# <refresh-index> to skip the package-index refresh (apt-get update) because
# an earlier install in the same run already did it; the default is to refresh.
_nvm_install_runtime_pkg() {
    local pkg="$1" refresh_index="${2:-1}" elevation_cmd=""
    if [[ "$(id -u)" -ne 0 ]]; then
        elevation_cmd="$(get-elevation-command)" || return 1
    fi
    # ${elevation_cmd} is unquoted on purpose: empty (running as root), it
    # must vanish rather than become an empty command word.
    case "${WORKBENCH_DISTRO:-unknown}" in
        rhel)
            # dnf, or yum on a host that only has yum (as _jq-install-rhel does).
            if command -v dnf &>/dev/null; then
                ${elevation_cmd} dnf install -y "${pkg}"
            else
                ${elevation_cmd} yum install -y "${pkg}"
            fi
            ;;
        debian)
            if [[ "${refresh_index}" -ne 0 ]]; then
                ${elevation_cmd} apt-get update || return 1
            fi
            ${elevation_cmd} apt-get install -y "${pkg}"
            ;;
        suse)   ${elevation_cmd} zypper --non-interactive install "${pkg}" ;;
        arch)   ${elevation_cmd} pacman -S --needed --noconfirm "${pkg}" ;;
        *)      return 1 ;;
    esac
}

# _nvm_ensure_node_runs <node-binary>
# Returns 0 when <node-binary> starts. When it fails only because a shared
# library is missing, installs the package that provides it and tries again.
# Bounded: the loader reports one missing library at a time, so a second one
# after the first is fixed is expected, but a loop is not.
_nvm_ensure_node_runs() {
    local node_bin="$1" out soname pkg attempt=0 max_attempts=3 refresh_index=1

    while [[ "${attempt}" -lt "${max_attempts}" ]]; do
        if out="$("${node_bin}" --version 2>&1)"; then
            return 0
        fi
        soname="$(_nvm_missing_soname "${out}")"
        if [[ -z "${soname}" ]]; then
            log_error "nvm: node does not start: ${out}"
            return 1
        fi
        pkg="$(_nvm_runtime_lib_package "${soname}")"
        if [[ -z "${pkg}" ]]; then
            log_error "nvm: node needs ${soname}, and workbench has no package name for it on this host: ${out}"
            return 1
        fi
        log_info "nvm: node needs ${soname} (package: ${pkg}) — installing it"
        if ! _nvm_install_runtime_pkg "${pkg}" "${refresh_index}"; then
            log_error "nvm: could not install ${pkg}. Install it yourself, then re-run 'wb tools install nvm'."
            return 1
        fi
        # The package index only needs refreshing once per run, however many
        # libraries turn out to be missing.
        refresh_index=0
        attempt=$((attempt + 1))
    done

    out="$("${node_bin}" --version 2>&1)" && return 0
    log_error "nvm: node still does not start after installing its libraries: ${out}"
    return 1
}

install-nvm() {
    log_info "Installing or updating nvm (Node Version Manager)..."
    command -v curl &>/dev/null || { log_error "curl is required"; return 1; }
    command -v git  &>/dev/null || log_warn "git not found — nvm self-update will be unavailable"

    NVM_DIR="$(_nvm_dir)"
    export NVM_DIR
    mkdir -p "${NVM_DIR}" || { log_error "Failed to create ${NVM_DIR}"; return 1; }

    _nvm_handle_system_node

    # Version is embedded in the install URL and changes over time — detect it,
    # falling back to a pinned version if the API is unreachable / rate-limited.
    local nvm_ver
    nvm_ver="$(_nvm_latest_version)"
    if [[ -z "${nvm_ver}" ]]; then
        nvm_ver="v0.40.5"
        log_warn "Could not query the latest nvm version (GitHub API rate limit?) — using ${nvm_ver}"
    fi
    log_info "Target nvm version: ${nvm_ver}"

    local install_url="https://raw.githubusercontent.com/nvm-sh/nvm/${nvm_ver}/install.sh"
    local tmp_script
    if ! tmp_script="$(mktemp)"; then
        log_error "nvm: mktemp failed — cannot create a temp file for the install script"
        return 1
    fi
    if ! _download_file_robust "${install_url}" "${tmp_script}" || [[ ! -s "${tmp_script}" ]]; then
        log_error "nvm: install script download failed or was empty"
        rm -f "${tmp_script}"
        return 1
    fi
    if ! bash "${tmp_script}"; then
        log_error "nvm install script failed"
        rm -f "${tmp_script}"
        return 1
    fi
    rm -f "${tmp_script}"

    # Load nvm now (replacing the lazy stubs from shell/development.sh).
    if [[ -s "${NVM_DIR}/nvm.sh" ]]; then
        unset -f nvm node npm npx yarn pnpm 2>/dev/null || true
        # shellcheck disable=SC1091
        source "${NVM_DIR}/nvm.sh"
    else
        log_error "nvm.sh not found at ${NVM_DIR} after install"
        return 1
    fi

    # Install current LTS if nothing is in use; set a default for new shells.
    # node_version names the Node this block settled on, for the start-up
    # check below. (`nvm current` reads "none" while an installed Node can't
    # start, so a rerun on a broken host takes the install branch; nvm
    # reports it already installed and the check below repairs it.)
    local current node_version
    current="$(nvm current 2>/dev/null)"
    if [[ -z "${current}" || "${current}" == "none" || "${current}" == "system" ]]; then
        log_info "No nvm-managed Node in use — installing latest LTS..."
        nvm install --lts || { log_error "nvm install --lts failed"; return 1; }
        nvm use --lts
        nvm alias default 'lts/*'
        node_version='lts/*'
    else
        log_info "nvm already managing Node ${current} — keeping it as the active version"
        nvm alias default &>/dev/null || nvm alias default "${current}"
        node_version="${current}"
    fi

    # nvm installs the official Node.js binary without running it, so a host
    # missing a library that binary links (libatomic on minimal images) gets
    # a Node that can't start and no error. Run it, and install the library
    # when that is the only thing wrong. Runs on reruns too, so
    # `wb tools upgrade nvm` repairs a host that is already broken.
    local node_bin
    node_bin="$(nvm which "${node_version}" 2>/dev/null)"
    if [[ -z "${node_bin}" || ! -x "${node_bin}" ]]; then
        log_error "nvm: cannot find the Node binary for ${node_version} to check that it starts"
        return 1
    fi
    _nvm_ensure_node_runs "${node_bin}" || return 1

    local node_ver npm_ver
    if ! node_ver="$(node --version)" || ! npm_ver="$(npm --version)"; then
        log_error "nvm: node or npm does not run after install"
        return 1
    fi
    log_info "nvm ready — node ${node_ver}, npm ${npm_ver}"

    echo
    echo "  nvm is loaded in this shell and lazy-loads in new shells. Common commands:"
    echo "    nvm install --lts      # install the latest LTS"
    echo "    nvm install 20         # install a specific major"
    echo "    nvm use 20             # switch versions"
    echo "    nvm alias default 20   # set the default for new shells"
}

# NOT `command -v nvm` — nvm is a shell FUNCTION sourced from
# ${NVM_DIR}/nvm.sh, never an on-disk executable. `wb tools` sources this
# file transiently in an isolated subprocess that never sources nvm.sh
# itself, so `command -v nvm` would report "not found" unconditionally
# regardless of whether nvm is actually installed — a systematic false
# negative, not a usable check. The on-disk artifact install-nvm itself
# checks (`[[ -s "${NVM_DIR}/nvm.sh" ]]`) is the only reliable signal.
installed-nvm() {
    [[ -s "$(_nvm_dir)/nvm.sh" ]]
}

# ── Microsoft Edit install ────────────────────────────────────────────────────

# _edit_arch_stem <version_string>
#   Prints the platform-specific asset stem, e.g. "edit-2.0.0-x86_64-linux-gnu"
#   Returns 1 on unsupported platform so callers can bail early.
_edit_arch_stem() {
    local normalized_ver="$1"
    local machine="${WORKBENCH_ARCH}"

    local arch os_tag
    case "${machine}" in
        x86_64)         arch="x86_64"  ;;
        aarch64|arm64)  arch="aarch64" ;;
        *) log_error "Unsupported architecture: ${machine}"; return 1 ;;
    esac

    case "${WORKBENCH_OS}" in
        Linux) os_tag="linux-gnu"    ;;
        Mac)   os_tag="apple-darwin" ;;
        *) log_error "Unsupported OS: ${WORKBENCH_OS}"; return 1 ;;
    esac

    printf 'edit-%s-%s-%s' "${normalized_ver}" "${arch}" "${os_tag}"
}

# _edit_asset_url <api_response> <stem>
_edit_asset_url() {
    local api_response="$1" stem="$2"
    _wb_gh_release_asset_url "${api_response}" "${stem}"
}

# _edit_extract <archive> <dest_dir>
#   Extracts .tar.gz, .tar.zst, or .zip into dest_dir.
_edit_extract() {
    local archive="$1" dest="$2"
    case "${archive}" in
        *.tar.gz)  tar -xzf "${archive}" -C "${dest}" ;;
        *.tar.zst)
            if command -v zstd &>/dev/null; then
                tar -I zstd -xf "${archive}" -C "${dest}"
            else
                # tar on recent Linux/macOS handles zstd natively
                tar -xf "${archive}" -C "${dest}"
            fi
            ;;
        *.zip) unzip -q "${archive}" -d "${dest}" ;;
        *) log_error "Unrecognised archive format: $(basename "${archive}")"; return 1 ;;
    esac
}

# _edit_install_from_api_response <api_response> <display_version>
#   Installs the release described by <api_response> (install-edit).
_edit_install_from_api_response() {
    local api_response="$1" display_ver="$2"
    local normalized_ver="${display_ver#v}"

    local stem
    stem="$(_edit_arch_stem "${normalized_ver}")" || return 1

    local download_url
    download_url="$(_edit_asset_url "${api_response}" "${stem}")"
    if [[ -z "${download_url}" ]]; then
        log_error "No release asset matching '${stem}' found for ${display_ver}"
        log_info "Assets available in this release:"
        printf '%s' "${api_response}" \
            | grep -Eo '"browser_download_url": *"[^"]+"' \
            | sed -E 's/.*"(https[^"]+)"/  \1/'
        return 1
    fi

    # Derive the archive filename from the URL so extraction uses the right handler
    local asset_name; asset_name="$(basename "${download_url}")"
    local tmp_dir;    tmp_dir="$(mktemp -d)"

    local digest
    digest="$(_wb_gh_asset_digest "${api_response}" "${download_url}")"
    if [[ -z "${digest}" ]]; then
        log_error "No published SHA-256 for ${asset_name} — refusing to install (security review M3)"
        rm -rf "${tmp_dir}"; return 1
    fi
    log_info "Downloading ${asset_name}..."
    if ! _wb_fetch_verified "${download_url}" "${tmp_dir}/${asset_name}" "${digest}"; then
        rm -rf "${tmp_dir}"; return 1
    fi

    log_info "Extracting ${asset_name}..."
    if ! _edit_extract "${tmp_dir}/${asset_name}" "${tmp_dir}"; then
        log_error "Extraction failed for ${asset_name}"
        rm -rf "${tmp_dir}"; return 1
    fi

    # -perm -u+x, not GNU-only -executable: this module targets macOS (BSD
    # find) too, per _edit_arch_stem's apple-darwin branch below.
    local binary; binary="$(command find "${tmp_dir}" -name "edit" -type f -perm -u+x | head -1)"
    if [[ -z "${binary}" ]]; then
        log_error "edit binary not found in archive — contents:"
        command find "${tmp_dir}" -type f | sed 's/^/  /'
        rm -rf "${tmp_dir}"; return 1
    fi

    mkdir -p "${HOME}/.local/bin"
    command cp "${binary}" "${HOME}/.local/bin/edit"
    chmod +x "${HOME}/.local/bin/edit"
    rm -rf "${tmp_dir}"
    log_info "Microsoft Edit ${normalized_ver} installed to ~/.local/bin/edit"
}

install-edit() {
    log_info "Installing or updating Microsoft Edit..."
    command -v curl &>/dev/null || { log_error "curl is required"; return 1; }
    command -v tar  &>/dev/null || { log_error "tar is required"; return 1; }

    # EDIT_VERSION=v2.0.0 wb tools install edit pins a release (D102).
    local api_response ver api_url="https://api.github.com/repos/microsoft/edit/releases/latest"
    if [[ -n "${EDIT_VERSION:-}" ]]; then
        grep -Eq '^v?[0-9]+(\.[0-9]+)*$' <<< "${EDIT_VERSION}" \
            || { log_error "edit: EDIT_VERSION must look like v2.0.0, not '${EDIT_VERSION}'"; return 1; }
        api_url="https://api.github.com/repos/microsoft/edit/releases/tags/${EDIT_VERSION}"
    fi
    api_response="$(curl -fsS "${api_url}")" \
        || { log_error "edit: could not query ${EDIT_VERSION:-the latest} release (not found, network or GitHub API rate limit)"; return 1; }
    ver="$(printf '%s' "${api_response}" | grep '"tag_name":' \
        | sed -E 's/.*"tag_name": *"([^"]+)".*/\1/')"
    [[ -z "${ver}" ]] && { log_error "Could not determine the edit version"; return 1; }

    log_info "Version: ${ver}"
    _edit_install_from_api_response "${api_response}" "${ver}"
}

installed-edit() {
    command -v edit &>/dev/null
}

# ── jq install ─────────────────────────────────────────────────────────────────

_jq-install-rhel() {
    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
    if command -v dnf &>/dev/null; then
        ${elevation_cmd} dnf install -y jq
    else
        ${elevation_cmd} yum install -y jq
    fi
}

_jq-install-debian() {
    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
    ${elevation_cmd} apt-get update
    ${elevation_cmd} apt-get install -y jq
}

_jq-install-suse() {
    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
    ${elevation_cmd} zypper install -y jq
}

_jq-install-arch() {
    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
    ${elevation_cmd} pacman -S --noconfirm jq
}

_jq-install-mac() {
    command -v brew &>/dev/null || { _devtools_brew_missing; return 1; }
    if command -v jq &>/dev/null; then brew upgrade jq; else brew install jq; fi
}

_jq-install-binary() {
    log_info "jq: falling back to binary install from GitHub releases..."
    command -v curl &>/dev/null || { log_error "curl is required"; return 1; }

    local api_response ver arch url tmp_dir
    api_response="$(curl -fsS https://api.github.com/repos/jqlang/jq/releases/latest)" \
        || { log_error "jq: could not query the latest release (network or GitHub API rate limit)"; return 1; }
    # jq tags are `jq-1.7.1`, not `v1.7.1`
    ver="$(printf '%s' "${api_response}" | grep '"tag_name":' \
        | sed -E 's/.*"tag_name": *"jq-([^"]+)".*/\1/' | head -1)"
    [[ -z "${ver}" ]] && { log_error "jq: could not determine latest version"; return 1; }

    case "${WORKBENCH_ARCH}" in
        x86_64)        arch="amd64" ;;
        aarch64|arm64) arch="arm64" ;;
        *) log_error "jq: unsupported architecture ${WORKBENCH_ARCH}"; return 1 ;;
    esac

    # Asset naming changed in 1.7: jq-linux64 → jq-linux-amd64
    url="$(_wb_gh_release_asset_url "${api_response}" "jq-linux-(${arch}|64)$")"
    [[ -z "${url}" ]] && { log_error "jq: no matching asset for linux/${arch}"; return 1; }

    local digest
    digest="$(_wb_gh_asset_digest "${api_response}" "${url}")"
    [[ -z "${digest}" ]] && digest="sums:https://github.com/jqlang/jq/releases/download/jq-${ver}/sha256sum.txt"
    tmp_dir="$(mktemp -d)"
    _wb_fetch_verified "${url}" "${tmp_dir}/jq" "${digest}" "${url##*/}" || { rm -rf "${tmp_dir}"; return 1; }
    mkdir -p "${HOME}/.local/bin"
    install -m 755 "${tmp_dir}/jq" "${HOME}/.local/bin/jq"
    rm -rf "${tmp_dir}"
    log_info "jq ${ver} installed to ~/.local/bin/jq"
}

install-jq() {
    log_info "Installing or updating jq..."

    case "${WORKBENCH_OS}" in
        Mac) _jq-install-mac; return $? ;;
        Linux) ;;
        *) log_error "Unsupported OS for jq install"; return 1 ;;
    esac

    local ok=1
    case "${WORKBENCH_DISTRO}" in
        rhel)   _jq-install-rhel   && ok=0 ;;
        debian) _jq-install-debian && ok=0 ;;
        suse)   _jq-install-suse   && ok=0 ;;
        arch)   _jq-install-arch   && ok=0 ;;
        *)      log_warn "jq: unknown distro (${WORKBENCH_DISTRO}) — trying binary install" ;;
    esac
    [[ "${ok}" -ne 0 ]] && { _jq-install-binary || return 1; }

    # shellcheck disable=SC2015
    command -v jq &>/dev/null \
        && log_info "jq installed: $(jq --version 2>/dev/null)" \
        || log_warn "jq not on PATH after install — check ~/.local/bin is in PATH"
}

installed-jq() {
    command -v jq &>/dev/null
}

# ── uv install ────────────────────────────────────────────────────────────────
#
# Fedora's own dnf repository, then a Homebrew formula on macOS, then a
# verified GitHub release tarball — never astral.sh's installer, which
# piped straight into a shell with no chance to verify anything first
# (security review M3).
#
# No UV_INSTALL_DIR-equivalent override needed: ~/.local/bin (the release
# tarball's install target below) is already on PATH via workbench-core's
# own env tier (shell/development.sh).

install-uv() {
    log_info "Installing or updating uv..."

    # Fedora ships uv in its own signed repositories (security review M3).
    if [[ -f /etc/fedora-release ]] && command -v dnf &>/dev/null; then
        local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
        if ${elevation_cmd} dnf install -y uv; then
            log_info "uv installed: $(uv --version 2>/dev/null)"
            return 0
        fi
        log_warn "uv not available from Fedora repositories — falling back to the GitHub release"
    fi

    if [[ "${WORKBENCH_OS}" == "Mac" ]] && command -v brew &>/dev/null; then
        if brew list uv &>/dev/null; then brew upgrade uv; else brew install uv; fi
        return $?
    fi

    _uv-install-release
}

# _uv-install-release
# Latest GitHub release archive, verified against its published .sha256,
# installed to ~/.local/bin (the same place astral's script used).
_uv-install-release() {
    command -v curl &>/dev/null || { log_error "uv: curl is required"; return 1; }
    command -v tar  &>/dev/null || { log_error "uv: tar is required"; return 1; }

    local api_response tag triple asset url tmp_dir dir
    api_response="$(curl -fsS https://api.github.com/repos/astral-sh/uv/releases/latest)" \
        || { log_error "uv: could not query the latest release (network or GitHub API rate limit)"; return 1; }
    tag="$(printf '%s' "${api_response}" | grep '"tag_name":' | sed -E 's/.*"tag_name": *"([^"]+)".*/\1/' | head -1)"
    [[ -z "${tag}" ]] && { log_error "uv: could not determine the latest version"; return 1; }

    case "${WORKBENCH_OS}/${WORKBENCH_ARCH}" in
        Linux/x86_64)               triple="x86_64-unknown-linux-gnu" ;;
        Linux/aarch64|Linux/arm64)  triple="aarch64-unknown-linux-gnu" ;;
        Mac/x86_64)                 triple="x86_64-apple-darwin" ;;
        Mac/arm64|Mac/aarch64)      triple="aarch64-apple-darwin" ;;
        *) log_error "uv: unsupported platform ${WORKBENCH_OS}/${WORKBENCH_ARCH}"; return 1 ;;
    esac

    asset="uv-${triple}.tar.gz"
    url="https://github.com/astral-sh/uv/releases/download/${tag}/${asset}"
    # Explicit template (trailing X's), not a bare `mktemp -d`: portable
    # across GNU and BSD/macOS mktemp alike.
    tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/uv-install.XXXXXX")" || return 1
    _wb_fetch_verified "${url}" "${tmp_dir}/${asset}" "hashfile:${url}.sha256" \
        || { rm -rf "${tmp_dir}"; return 1; }
    tar -xzf "${tmp_dir}/${asset}" -C "${tmp_dir}" \
        || { log_error "uv: failed to extract ${asset}"; rm -rf "${tmp_dir}"; return 1; }

    dir="${tmp_dir}/uv-${triple}"
    [[ -x "${dir}/uv" && -x "${dir}/uvx" ]] \
        || { log_error "uv: binaries not found in ${asset}"; rm -rf "${tmp_dir}"; return 1; }
    mkdir -p "${HOME}/.local/bin"
    if ! install -m 755 "${dir}/uv" "${HOME}/.local/bin/uv" \
        || ! install -m 755 "${dir}/uvx" "${HOME}/.local/bin/uvx"; then
        log_error "uv: failed to install into ~/.local/bin"
        rm -rf "${tmp_dir}"
        return 1
    fi
    rm -rf "${tmp_dir}"
    log_info "uv ${tag} installed to ~/.local/bin"
}

installed-uv() {
    command -v uv &>/dev/null
}

# ── mise install ──────────────────────────────────────────────────────────────
#
# Never mise's own install script piped into a shell (security review M3).
# The release route downloads from github.com only and checks the archive
# against SHASUMS256.asc, which mise clearsigns with its release GPG key. The
# key is embedded below and pinned by fingerprint; the user's keyring is
# never read or written. The hash comes from the text gpg verified, never
# from a separately downloaded SHASUMS256.txt.
#
# Routes: an existing ~/.local/bin/mise is upgraded in place (that is where
# mise's own script installs it); a mise that Homebrew or pacman owns is
# upgraded by them; any other mise on PATH is left alone (D110). With no
# mise: Homebrew on macOS, pacman on Arch, the release everywhere else.
# WORKBENCH_MISE_ROUTE=release skips the package-manager routes for a new
# install.
#
# MISE_VERSION=v2026.12.0 installs one release, once (same variable as mise's
# script). WORKBENCH_MISE_VERSION is the standing pin that `mise-pin` writes
# (shell/mise-pin.sh): it holds `wb tools upgrade mise` on that release and
# needs the release route, because Homebrew and pacman cannot install a
# chosen version. Unpinned, the newest stable release at least
# WORKBENCH_MISE_MIN_RELEASE_AGE_HOURS old (default 24, as mise's own
# self-update) is used, and an installed newer mise is never downgraded.

# mise release signing key. Fetched 2026-12-20 from both
# https://mise.jdx.dev/gpg-key.pub and the keys.openpgp.org copy for this
# fingerprint; both hold the same primary key. Primary key only, minimal
# export (it carries its encryption subkey). RSA 4096, created 2024-01-02,
# expires 2028-01-02.
# Fingerprint: 24853EC9F655CE80B48E6C3A8B81C9D17413A06D
_MISE_RELEASE_KEY_FPR="24853EC9F655CE80B48E6C3A8B81C9D17413A06D"  # gitleaks:allow -- mise's published release-signing key fingerprint, public by design
_mise_release_public_key() {
    command cat <<'EOF'
-----BEGIN PGP PUBLIC KEY BLOCK-----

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
S1GIqgTqW7TRaQRg
=yIM2
-----END PGP PUBLIC KEY BLOCK-----
EOF
}

# The release tag shape, shared by MISE_VERSION and WORKBENCH_MISE_VERSION.
# shell/mise-pin.sh carries an identical copy (a test compares the two).
_MISE_VERSION_RE='^v?[0-9]{4}\.[0-9]+\.[0-9]+$'

# First line of the self-update instructions file this installer writes while
# mise is pinned. Only a file that starts with it is ever changed or removed.
_MISE_PIN_MARKER="# Managed by workbench-devtools (mise-pin). mise-unpin removes this file."

# _mise_verify_sums <asc-file> <out-file>
# Verifies the clearsigned <asc-file> against the embedded key in a throwaway
# keyring and writes the signed text to <out-file>. Succeeds only when gpg
# reports VALIDSIG whose primary-key fingerprint is the pin, with no bad,
# expired or revoked signature reported.
_mise_verify_sums() {
    local asc="$1" out="$2" gnupg_home status primary rc
    if ! command -v gpg &>/dev/null; then
        log_error "mise: gpg is required to verify the release (install the gnupg package)"
        return 1
    fi
    gnupg_home="$(mktemp -d)" || return 1
    if ! _mise_release_public_key \
        | gpg --homedir "${gnupg_home}" --batch --dearmor --output "${gnupg_home}/mise.gpg" 2>"${gnupg_home}/gpg.err"; then
        log_error "mise: failed to import the embedded signing key: $(head -n 3 "${gnupg_home}/gpg.err" | tr '\n' ' ')"
        rm -rf "${gnupg_home}"
        return 1
    fi
    rm -f "${out}"
    # gpg, not gpgv: gpgv 2.5 ignores --output and writes no signed text. The
    # options keep gpg to the one keyring: no default keyring, no key
    # retrieval, no dirmngr.
    status="$(gpg --homedir "${gnupg_home}" --batch --no-tty --disable-dirmngr \
        --no-auto-key-retrieve --no-default-keyring --keyring "${gnupg_home}/mise.gpg" \
        --status-fd 1 --output "${out}" --decrypt "${asc}" 2>/dev/null)"
    rc=$?
    rm -rf "${gnupg_home}"

    case "${status}" in
        *"[GNUPG:] EXPKEYSIG"*|*"[GNUPG:] REVKEYSIG"*)
            log_error "mise: the release is signed with an expired or revoked key — workbench-devtools needs an updated key; refusing to install"
            rm -f "${out}"; return 1 ;;
        *"[GNUPG:] BADSIG"*|*"[GNUPG:] ERRSIG"*|*"[GNUPG:] EXPSIG"*)
            log_error "mise: SHASUMS256.asc failed signature verification — refusing to install"
            rm -f "${out}"; return 1 ;;
    esac
    primary="$(printf '%s\n' "${status}" \
        | awk '$1 == "[GNUPG:]" && $2 == "VALIDSIG" { print toupper($NF); exit }')"
    if [[ "${rc}" -ne 0 || "${primary}" != "${_MISE_RELEASE_KEY_FPR}" || ! -s "${out}" ]]; then
        log_error "mise: SHASUMS256.asc is not signed by mise's release key — refusing to install"
        rm -f "${out}"
        return 1
    fi
    return 0
}

# _mise_signed_hash <verified-sums> <asset-name>
# The lowercase SHA-256 for <asset-name> from verified sums text. Lines are
# "<hex>  ./<asset>" (mise runs sha256sum ./*); bare and "*"-prefixed names
# are accepted too.
_mise_signed_hash() {
    awk -v want="$2" '
        $2 == "./" want || $2 == want || $2 == "*" want { print tolower($1); exit }
    ' "$1"
}

# _mise_platform
# Prints the release platform: linux-x64, linux-arm64, linux-armv7 (each with
# a -musl suffix on a musl host), macos-x64 or macos-arm64.
_mise_platform() {
    local platform
    case "${WORKBENCH_OS}/${WORKBENCH_ARCH}" in
        Linux/x86_64)               platform="linux-x64" ;;
        Linux/aarch64|Linux/arm64)  platform="linux-arm64" ;;
        Linux/armv7l)               platform="linux-armv7" ;;
        Mac/x86_64)                 platform="macos-x64" ;;
        Mac/arm64|Mac/aarch64)      platform="macos-arm64" ;;
        *) log_error "mise: unsupported platform ${WORKBENCH_OS}/${WORKBENCH_ARCH}"; return 1 ;;
    esac
    if [[ "${WORKBENCH_OS}" == "Linux" ]] && _mise_is_musl; then
        platform="${platform}-musl"
    fi
    printf '%s\n' "${platform}"
}

# _mise_is_musl — true when the C library's loader is musl's. Each glob match
# is tested with -e, so an unmatched pattern (left as written) is not a hit.
_mise_is_musl() {
    local loader found=false
    for loader in /lib/ld-musl-*.so.1; do
        [[ -e "${loader}" ]] && found=true
    done
    [[ "${found}" == "true" ]]
}

# _mise_epoch <iso8601-Z>
# Seconds since the epoch: GNU date first, then BSD date. Non-zero when
# neither can read the timestamp.
_mise_epoch() {
    date -u -d "$1" +%s 2>/dev/null \
        || date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$1" +%s 2>/dev/null
}

# _mise_version_cmp <a> <b>
# Compares two YYYY.M.P versions field by field, numerically (a leading v is
# ignored). Prints -1, 0 or 1. Private: core's own semver compare isn't
# Core API.
_mise_version_cmp() {
    local a="${1#v}" b="${2#v}" a1 a2 a3 b1 b2 b3 rank_a rank_b
    IFS=. read -r a1 a2 a3 <<< "${a}"
    IFS=. read -r b1 b2 b3 <<< "${b}"
    # Digits only, so a suffix such as -rc1 can't break the arithmetic; 10# keeps
    # a leading zero from reading as octal.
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

# _mise_pick_release <releases-json> <min-age-hours>
# Prints the tag of the first release (the API lists newest first) that is
# neither a draft nor a prerelease and, when <min-age-hours> is above 0, was
# published at least that many hours ago. Prints nothing when none qualifies.
_mise_pick_release() {
    local releases_json="$1" min_hours="$2"
    local now="" key="" value="" tag="" draft="" prerelease="" epoch="" age_hours="" extracted=""

    if [[ "${min_hours}" -gt 0 ]]; then
        if _mise_epoch "2020-01-01T00:00:00Z" >/dev/null; then
            now="$(date -u +%s)"
        else
            log_warn "mise: can't read dates on this host — ignoring the release-age delay"
            min_hours=0
        fi
    fi

    extracted="$(printf '%s\n' "${releases_json}" \
        | grep -oE '"(tag_name|draft|prerelease|published_at)": *("[^"]*"|true|false|null)' \
        | sed -E 's/^"([a-z_]+)": *"?([^"]*)"?$/\1 \2/')"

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
                if [[ "${min_hours}" -gt 0 ]]; then
                    epoch="$(_mise_epoch "${value}")" || continue
                    age_hours=$(( (now - epoch) / 3600 ))
                    [[ "${age_hours}" -ge "${min_hours}" ]] || continue
                fi
                printf '%s\n' "${tag}"
                return 0
                ;;
        esac
    done <<< "${extracted}"
    return 0
}

# _mise_installed_version
# The version of ~/.local/bin/mise: the first field of `mise --version`
# (stdout only). Call it only when that file is executable.
_mise_installed_version() {
    "${HOME}/.local/bin/mise" --version 2>/dev/null | awk 'NR == 1 { print $1; exit }'
}

# _mise_which — the mise program file on PATH, or nothing. A shell function
# or alias called mise (what `mise activate` defines) doesn't count.
_mise_which() {
    if [[ -n "${ZSH_VERSION:-}" ]]; then
        whence -p mise 2>/dev/null
    else
        type -P mise 2>/dev/null
    fi
}

# _mise_owner
# Who put the mise that is in use there: none (no mise anywhere), release
# (~/.local/bin/mise), brew, pacman, or other:<path>. shell/mise-pin.sh
# carries the same rules as _mise_pin_owner (a test compares the two).
_mise_owner() {
    local program
    if [[ -e "${HOME}/.local/bin/mise" ]]; then
        printf 'release\n'
        return 0
    fi
    program="$(_mise_which)"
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

# _mise_instructions_file — where mise looks for update instructions, for
# ~/.local/bin/mise: the install prefix is two levels above the binary.
_mise_instructions_file() {
    printf '%s\n' "${HOME}/.local/lib/mise/mise-self-update-instructions.toml"
}

# _mise_pin_sync_self_update <tag-or-empty>
# Pinned: (re)writes the instructions file so mise self-update and its
# automatic updates refuse and name the pin. Unpinned: removes the file
# only when workbench wrote it. Never touches a file it didn't write.
_mise_pin_sync_self_update() {
    local tag="$1" file first="" marker_dir
    file="$(_mise_instructions_file)"
    for marker_dir in lib lib/mise lib64/mise; do
        if [[ -e "${HOME}/.local/${marker_dir}/.disable-self-update" ]]; then
            log_debug "mise: self-update is already off (${HOME}/.local/${marker_dir}/.disable-self-update, not written by workbench)"
        fi
    done
    if [[ -f "${file}" ]]; then
        { IFS= read -r first < "${file}"; } 2>/dev/null
        if [[ "${first}" != "${_MISE_PIN_MARKER}" ]]; then
            log_warn "mise: ${file} wasn't written by workbench — leaving it"
            return 0
        fi
    fi
    if [[ -z "${tag}" ]]; then
        rm -f "${file}"
        rmdir "$(dirname "${file}")" 2>/dev/null || true
        return 0
    fi
    mkdir -p "$(dirname "${file}")" || return 1
    printf '%s\nmessage = "mise is pinned to %s by workbench. Run mise-unpin to follow releases, or mise-pin <version> to change the pin.\\n"\n' \
        "${_MISE_PIN_MARKER}" "${tag}" > "${file}"
}

# _mise_install_release <want-tag-or-empty> <min-age-hours> <pin-tag-or-empty>
# The release route. <want-tag> installs exactly that release (older
# included); empty takes the newest stable release old enough. <pin-tag> is
# the standing pin, which decides the self-update instructions file: a
# one-off MISE_VERSION is not a pin.
_mise_install_release() {
    local want_tag="$1" min_hours="$2" pin_tag="$3"
    local tag="" installed="" api_json="" asset="" asset_re="" platform="" url="" asc_url="" tmp_dir="" rc=0

    command -v curl &>/dev/null || { log_error "mise: curl is required"; return 1; }
    command -v tar  &>/dev/null || { log_error "mise: tar is required"; return 1; }

    if [[ -x "${HOME}/.local/bin/mise" ]]; then
        installed="$(_mise_installed_version)"
    fi

    if [[ -n "${want_tag}" ]]; then
        tag="${want_tag}"
        # Known tag and already installed: nothing to ask GitHub.
        if [[ -n "${installed}" && "${installed}" == "${tag#v}" ]]; then
            _mise_report_installed "${installed}" "${pin_tag}"
            _mise_pin_sync_self_update "${pin_tag}"
            return $?
        fi
    else
        api_json="$(curl -fsS "https://api.github.com/repos/jdx/mise/releases?per_page=20")" \
            || { log_error "mise: could not list releases (network or GitHub API rate limit)"; return 1; }
        tag="$(_mise_pick_release "${api_json}" "${min_hours}")"
        if [[ -z "${tag}" ]]; then
            log_error "mise: no stable release is ${min_hours} hours old yet — set MISE_VERSION=v<release> to pick one"
            return 1
        fi
        if [[ -n "${installed}" ]]; then
            case "$(_mise_version_cmp "${installed}" "${tag}")" in
                0)
                    _mise_report_installed "${installed}" "${pin_tag}"
                    _mise_pin_sync_self_update "${pin_tag}"
                    return $? ;;
                1)
                    log_info "mise ${installed} is newer than ${tag} — keeping it"
                    _mise_pin_sync_self_update "${pin_tag}"
                    return $? ;;
            esac
        fi
    fi

    api_json="$(curl -fsS "https://api.github.com/repos/jdx/mise/releases/tags/${tag}")" \
        || { log_error "mise: could not read release ${tag} (no such release, network or GitHub API rate limit)"; return 1; }

    platform="$(_mise_platform)" || return 1
    asset="mise-${tag}-${platform}.tar.gz"
    asset_re="$(printf '%s' "${asset}" | sed 's/\./\\./g')"
    url="$(_wb_gh_release_asset_url "${api_json}" "/${asset_re}\$")"
    asc_url="$(_wb_gh_release_asset_url "${api_json}" '/SHASUMS256\.asc$')"
    if [[ -z "${url}" || -z "${asc_url}" || "${url##*/}" != "${asset}" || "${asc_url##*/}" != "SHASUMS256.asc" ]]; then
        log_error "mise: release ${tag} has no ${asset} and SHASUMS256.asc — refusing to install"
        return 1
    fi
    case "${url}:${asc_url}" in
        "https://github.com/jdx/mise/releases/download/"*":https://github.com/jdx/mise/releases/download/"*) ;;
        *) log_error "mise: release assets are not on github.com/jdx/mise — refusing to install"; return 1 ;;
    esac

    # Explicit template (trailing X's): portable across GNU and BSD mktemp.
    tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/mise-install.XXXXXX")" || return 1
    _mise_install_release_verified "${tmp_dir}" "${tag}" "${asset}" "${url}" "${asc_url}" "${api_json}"
    rc=$?
    rm -rf "${tmp_dir}"
    [[ "${rc}" -eq 0 ]] || return "${rc}"

    _mise_pin_sync_self_update "${pin_tag}"
}

# _mise_report_installed <installed-version> <pin-tag-or-empty>
_mise_report_installed() {
    if [[ -n "$2" && "${2#v}" == "$1" ]]; then
        log_info "mise ${2} is installed and pinned"
    else
        log_info "mise $1 is already installed"
    fi
}

# _mise_install_release_verified <tmp> <tag> <asset> <url> <asc-url> <api-json>
# Download, verify, extract and install. The caller removes <tmp>.
_mise_install_release_verified() {
    local tmp_dir="$1" tag="$2" asset="$3" url="$4" asc_url="$5" api_json="$6"
    local sums_file="${tmp_dir}/SHASUMS256.verified" signed_hex="" gh_digest="" version_out="" staged="" man_staged=""

    log_info "Downloading mise ${tag} signature..."
    _download_file_robust "${asc_url}" "${tmp_dir}/SHASUMS256.asc" || return 1
    _mise_verify_sums "${tmp_dir}/SHASUMS256.asc" "${sums_file}" || return 1
    signed_hex="$(_mise_signed_hash "${sums_file}" "${asset}")"
    if ! grep -Eq '^[0-9a-f]{64}$' <<< "${signed_hex}"; then
        log_error "mise: the signed checksums have no SHA-256 for ${asset} — refusing to install"
        return 1
    fi

    gh_digest="$(_wb_gh_asset_digest "${api_json}" "${url}")"
    if [[ -n "${gh_digest}" && "${gh_digest}" != "${signed_hex}" ]]; then
        log_error "mise: GitHub's digest and mise's signed checksum disagree for ${asset} — refusing to install"
        return 1
    fi

    log_info "Downloading ${asset}..."
    _wb_fetch_verified "${url}" "${tmp_dir}/${asset}" "${signed_hex}" || return 1
    tar -xzf "${tmp_dir}/${asset}" -C "${tmp_dir}" \
        || { log_error "mise: failed to extract ${asset}"; return 1; }
    if [[ ! -x "${tmp_dir}/mise/bin/mise" ]]; then
        log_error "mise: mise/bin/mise not found in ${asset}"
        return 1
    fi
    version_out="$("${tmp_dir}/mise/bin/mise" --version 2>/dev/null | awk 'NR == 1 { print $1; exit }')"
    if [[ "${version_out}" != "${tag#v}" ]]; then
        log_error "mise: the downloaded binary reports '${version_out}', not ${tag#v} — refusing to install"
        return 1
    fi

    # Stage next to the destination and rename into place: replacing a running
    # mise never hits ETXTBSY, and an interrupted install leaves no partial file.
    mkdir -p "${HOME}/.local/bin" || return 1
    staged="$(mktemp "${HOME}/.local/bin/.mise.XXXXXX")" || return 1
    if ! command cp "${tmp_dir}/mise/bin/mise" "${staged}" \
        || ! chmod 0755 "${staged}" \
        || ! mv -f "${staged}" "${HOME}/.local/bin/mise"; then
        rm -f "${staged}"
        log_error "mise: failed to install into ~/.local/bin"
        return 1
    fi

    if [[ -f "${tmp_dir}/mise/man/man1/mise.1" ]]; then
        if mkdir -p "${HOME}/.local/share/man/man1" \
            && man_staged="$(mktemp "${HOME}/.local/share/man/man1/.mise.XXXXXX")" \
            && command cp "${tmp_dir}/mise/man/man1/mise.1" "${man_staged}" \
            && chmod 0644 "${man_staged}" \
            && mv -f "${man_staged}" "${HOME}/.local/share/man/man1/mise.1"; then
            :
        else
            [[ -n "${man_staged}" ]] && rm -f "${man_staged}"
            log_warn "mise: could not install the man page"
        fi
    fi
    log_info "mise ${tag#v} installed to ~/.local/bin/mise (signature verified)"
}

# _mise_next_steps — printed after any successful install route.
_mise_next_steps() {
    log_info "mise is installed. Open a new shell, or run 'wb reload', to activate it."
    log_info "  Try: mise use -g node@lts"
    log_info "  Activation, set with WORKBENCH_MISE_ACTIVATE in settings.sh:"
    log_info "    shims (default)  tools resolve when run; no prompt hook, so it suits direnv"
    log_info "    full             prompt hook; also loads [env] from mise.toml and enables 'mise shell'"
    log_info "    off              workbench does not activate mise"
    log_info "  Check with 'mise doctor'. In shims mode it reports 'activated: no' and 'shims_on_path: yes', which is correct."
    log_info "  Scripts, cron and programs started outside a shell: 'wb module docs devtools languages' (mise, non-interactive shells)."
}

install-mise() {
    log_info "Installing or updating mise..."

    local route_setting="${WORKBENCH_MISE_ROUTE:-auto}"
    case "${route_setting}" in
        auto|release) ;;
        *) log_error "mise: WORKBENCH_MISE_ROUTE must be auto or release, not '${route_setting}'"; return 1 ;;
    esac

    # Which version: MISE_VERSION (one-off) > WORKBENCH_MISE_VERSION (the pin)
    # > unpinned. Both are checked before any request, whichever one wins: a
    # malformed pin is never written into the self-update instructions.
    local pin_tag="" want_tag="" pin_source="" min_hours="${WORKBENCH_MISE_MIN_RELEASE_AGE_HOURS:-24}"
    if [[ -n "${WORKBENCH_MISE_VERSION:-}" ]]; then
        grep -Eq "${_MISE_VERSION_RE}" <<< "${WORKBENCH_MISE_VERSION}" \
            || { log_error "mise: WORKBENCH_MISE_VERSION must look like v2026.12.0, not '${WORKBENCH_MISE_VERSION}'"; return 1; }
        pin_tag="v${WORKBENCH_MISE_VERSION#v}"
    fi
    if [[ -n "${MISE_VERSION:-}" ]]; then
        grep -Eq "${_MISE_VERSION_RE}" <<< "${MISE_VERSION}" \
            || { log_error "mise: MISE_VERSION must look like v2026.12.0, not '${MISE_VERSION}'"; return 1; }
        pin_source="MISE_VERSION"
        want_tag="v${MISE_VERSION#v}"
    elif [[ -n "${pin_tag}" ]]; then
        pin_source="WORKBENCH_MISE_VERSION"
        want_tag="${pin_tag}"
    fi
    if [[ -z "${want_tag}" ]]; then
        grep -Eq '^[0-9]+$' <<< "${min_hours}" \
            || { log_error "mise: WORKBENCH_MISE_MIN_RELEASE_AGE_HOURS must be a whole number of hours, not '${min_hours}'"; return 1; }
    fi

    local owner rc=0 elevation_cmd
    owner="$(_mise_owner)"

    if [[ -n "${pin_tag}" ]]; then
        case "${owner}" in
            brew|pacman|other:*)
                log_error "mise: pinned to ${pin_tag}, but the mise in use is owned by ${owner#other:} and cannot be held on one release."
                log_error "mise: remove it, then run 'mise-pin ${pin_tag#v}' (Homebrew: 'brew uninstall mise'; pacman: 'sudo pacman -R mise')."
                return 1 ;;
        esac
    fi
    case "${pin_source}" in
        WORKBENCH_MISE_VERSION)
            log_info "mise: pinned to ${pin_tag} (mise-unpin to follow releases)" ;;
        MISE_VERSION)
            case "${owner}" in
                brew|pacman|other:*)
                    log_warn "mise: MISE_VERSION is ignored — mise is installed by ${owner#other:}, which installs its own version" ;;
                *)
                    log_info "mise: installing ${want_tag} (MISE_VERSION)"
                    [[ -n "${pin_tag}" ]] && log_info "mise: the pin ${pin_tag} stays in place" ;;
            esac ;;
    esac

    case "${owner}" in
        release)
            _mise_install_release "${want_tag}" "${min_hours}" "${pin_tag}"
            rc=$?
            ;;
        brew)
            brew upgrade mise
            rc=$?
            ;;
        pacman)
            elevation_cmd="$(get-elevation-command)" || return 1
            ${elevation_cmd} pacman -S --needed --noconfirm mise
            rc=$?
            ;;
        other:*)
            log_info "mise: ${owner#other:} was not installed by workbench — leaving it. Update it with the package manager or tool that installed it."
            log_info "mise: to move to workbench's signed install, remove it, then run 'wb tools install mise'."
            return 0
            ;;
        none)
            if [[ -n "${pin_tag}" || "${route_setting}" == "release" ]]; then
                _mise_install_release "${want_tag}" "${min_hours}" "${pin_tag}"
                rc=$?
            elif [[ "${WORKBENCH_OS}" == "Mac" ]] && command -v brew &>/dev/null; then
                brew install mise
                rc=$?
            elif [[ "${WORKBENCH_DISTRO}" == "arch" ]]; then
                elevation_cmd="$(get-elevation-command)" || return 1
                ${elevation_cmd} pacman -S --needed --noconfirm mise
                rc=$?
            else
                _mise_install_release "${want_tag}" "${min_hours}" "${pin_tag}"
                rc=$?
            fi
            ;;
    esac
    [[ "${rc}" -eq 0 ]] || return "${rc}"
    _mise_next_steps
}

installed-mise() {
    command -v mise &>/dev/null
}

# ── snapd install ─────────────────────────────────────────────────────────────
install-snapd() {
    log_info "Installing or configuring snapd..."
    [[ "${WORKBENCH_OS}" != "Linux" ]] && { log_error "snapd is Linux-only"; return 1; }

    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
    local snap_present=false
    command -v snap &>/dev/null && snap_present=true

    # ── Package install ───────────────────────────────────────────────────────
    if [[ "${snap_present}" == "false" ]]; then
        case "${WORKBENCH_DISTRO}" in
            rhel)
                if command -v dnf &>/dev/null; then
                    ${elevation_cmd} dnf install -y epel-release 2>/dev/null || true
                    ${elevation_cmd} dnf install -y snapd
                elif command -v yum &>/dev/null; then
                    ${elevation_cmd} yum install -y epel-release 2>/dev/null || true
                    ${elevation_cmd} yum install -y snapd
                else
                    log_error "snapd: neither dnf nor yum found"; return 1
                fi
                ;;
            debian)
                ${elevation_cmd} apt-get update
                ${elevation_cmd} apt-get install -y snapd
                ;;
            suse)
                # Tumbleweed and Leap use different repo URLs; Tumbleweed also
                # needs snapd.apparmor enabled.
                local os_name opensuse_repo_url
                # shellcheck disable=SC1091
                os_name="$(. /etc/os-release 2>/dev/null && echo "${NAME:-}")"

                if grep -qi 'tumbleweed' <<< "${os_name}"; then
                    opensuse_repo_url="https://download.opensuse.org/repositories/system:/snappy/openSUSE_Tumbleweed/"
                else
                    # Leap (and any other SUSE variant) — version-specific URL
                    local opensuse_ver
                    # shellcheck disable=SC1091
                    opensuse_ver="$(. /etc/os-release 2>/dev/null && echo "${VERSION_ID:-15.6}")"
                    opensuse_repo_url="https://download.opensuse.org/repositories/system:/snappy/openSUSE_Leap_${opensuse_ver}/"
                fi

                if ! zypper lr 2>/dev/null | grep -qi 'snappy'; then
                    # No pinned key for the snappy repo, and auto-importing
                    # whatever key it serves makes that key a root trust
                    # anchor (security status N8). Leave adding it to you.
                    log_error "snapd: add the openSUSE snappy repository and accept its key yourself (snapcraft.io/docs/installing-snap-on-opensuse), then run 'wb tools install snapd' again:"
                    log_error "  sudo zypper addrepo --refresh ${opensuse_repo_url} snappy && sudo zypper refresh snappy"
                    return 1
                fi
                log_info "snapd: snappy repo present"
                ${elevation_cmd} zypper install -y snapd
                ;;
            arch)
                # snapd is AUR-only on Arch: an unreviewed build script, run
                # as you, then installed as root. Opt-in only
                # (workbench-core docs/decisions-log.md D100).
                if [[ "${WORKBENCH_ALLOW_AUR:-false}" != "true" ]]; then
                    log_warn "snapd: on Arch it comes from the AUR, which workbench uses only with WORKBENCH_ALLOW_AUR=true in ~/.config/workbench/local/settings.sh. To install it yourself:"
                    log_warn "  yay -S snapd"
                    log_warn "  (or: git clone https://aur.archlinux.org/snapd.git && cd snapd && makepkg -si)"  # wb-allow-bare: text shown to the user, not run
                    return 1
                fi
                if command -v yay &>/dev/null; then
                    yay -S --noconfirm snapd
                else
                    log_info "snapd: yay not found — cloning snapd from AUR..."
                    local tmp_dir; tmp_dir="$(mktemp -d)"
                    git clone https://aur.archlinux.org/snapd.git "${tmp_dir}/snapd" \
                        || { log_error "Failed to clone snapd AUR package"; rm -rf "${tmp_dir}"; return 1; }
                    ( builtin cd "${tmp_dir}/snapd" && makepkg -si --noconfirm )
                    rm -rf "${tmp_dir}"
                fi
                ;;
            *)
                log_error "snapd: unsupported distro (${WORKBENCH_DISTRO})"; return 1
                ;;
        esac
        command -v snap &>/dev/null && snap_present=true
    else
        log_info "snapd: snap binary already present — skipping package install"
    fi

    [[ "${snap_present}" == "false" ]] \
        && { log_error "snapd: snap not on PATH after install"; return 1; }

    # ── systemd socket ────────────────────────────────────────────────────────
    if command -v systemctl &>/dev/null && systemctl is-system-running &>/dev/null; then
        if ! systemctl is-enabled snapd.socket &>/dev/null; then
            log_info "snapd: enabling snapd.socket..."
            ${elevation_cmd} systemctl enable --now snapd.socket
        else
            log_info "snapd: snapd.socket already enabled"
        fi

        # Tumbleweed requires snapd.apparmor in addition to snapd.socket
        local os_name
        # shellcheck disable=SC1091
        os_name="$(. /etc/os-release 2>/dev/null && echo "${NAME:-}")"
        if grep -qi 'tumbleweed' <<< "${os_name}"; then
            if ! systemctl is-enabled snapd.apparmor &>/dev/null; then
                log_info "snapd: enabling snapd.apparmor (Tumbleweed)..."
                ${elevation_cmd} systemctl enable --now snapd.apparmor
            else
                log_info "snapd: snapd.apparmor already enabled"
            fi
        fi
    else
        log_warn "snapd: systemd not active — start snapd.socket manually when available"
    fi

    # ── Classic confinement symlink ───────────────────────────────────────────
    if [[ ! -e /snap ]]; then
        log_info "snapd: creating /snap symlink for classic confinement..."
        ${elevation_cmd} ln -s /var/lib/snapd/snap /snap
    else
        log_info "snapd: /snap already exists"
    fi

    log_info "snapd ready: $(snap version 2>/dev/null | grep snapd | awk '{print $2}')"
    log_info "You may need to log out and back in for PATH changes to take effect."
}

# snapd's CLI command is `snap`, not `snapd` (that's the daemon name) —
# mirrors install-snapd's own check.
installed-snapd() {
    command -v snap &>/dev/null
}
