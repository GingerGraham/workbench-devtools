#!/usr/bin/env bash
# shell/installers-editors.sh — workbench-devtools
# install-vscode, install-vscode-insiders, install-zed and their installed-*
# predicates (workbench-core docs/decisions-log.md D197).
#
# This file stands alone: `wb tools` sources only the file that holds the
# install-<name> it runs, so helpers in shell/installers.sh are not visible
# here. It runs only in bash, and keeps to bash 3.2.
#
# An existing install is updated the way it was installed, and never replaced
# or joined by a second copy (D148).

# ── Shared ────────────────────────────────────────────────────────────────────

# Same text as _devtools_brew_missing in shell/installers.sh.
_editors_brew_missing() {
    if command -v workbench_tools_lookup &>/dev/null && workbench_tools_lookup brew &>/dev/null; then
        log_error "brew is required on macOS. Install it with: wb tools install brew"
    else
        log_error "brew is required on macOS. Install Homebrew from https://brew.sh, then run this again."
    fi
}

# _editors_flatpak_scope <app-id> — prints user and/or system, one per line.
_editors_flatpak_scope() {
    command -v flatpak &>/dev/null || return 0
    flatpak info --user "$1" &>/dev/null && echo "user"
    flatpak info --system "$1" &>/dev/null && echo "system"
    return 0
}

# _editors_refuse_wsl <editor name>
# Returns 0, after explaining, when this is WSL.
_editors_refuse_wsl() {
    [[ "${WORKBENCH_WSL:-false}" == "true" ]] || return 1
    log_error "$1: this is WSL. Install $1 on Windows and connect it to this distro; workbench does not install the Linux build here."
    return 0
}

# ── VS Code ───────────────────────────────────────────────────────────────────
# Stable is the package `code`, Insiders is `code-insiders`. Both come from the
# same Microsoft repository, so one repo definition serves the two.

# Microsoft's signing key, the same pin as workbench-cloud's Azure CLI
# installer. Published at https://learn.microsoft.com/en-us/linux/packages
_VSCODE_KEY_FPR="BC528686B50D79E339D3721CEB3E94ADBE1229CF"  # gitleaks:allow -- public fingerprint
_VSCODE_KEY_URL="https://packages.microsoft.com/keys/microsoft.asc"
_VSCODE_RPM_URL="https://packages.microsoft.com/yumrepos/vscode"
_VSCODE_APT_URL="https://packages.microsoft.com/repos/code"
_VSCODE_APT_KEYRING="/etc/apt/keyrings/workbench-vscode.gpg"

_vscode_label() {
    case "$1" in
        code-insiders) echo "VS Code Insiders" ;;
        *)             echo "VS Code" ;;
    esac
}

_vscode_cask() {
    case "$1" in
        code-insiders) echo "visual-studio-code@insiders" ;;
        *)             echo "visual-studio-code" ;;
    esac
}

_vscode_mac_app() {
    case "$1" in
        code-insiders) echo "Visual Studio Code - Insiders.app" ;;
        *)             echo "Visual Studio Code.app" ;;
    esac
}

_vscode_arch_pkg() {
    case "$1" in
        code-insiders) echo "visual-studio-code-insiders-bin" ;;
        *)             echo "visual-studio-code-bin" ;;
    esac
}

# _vscode_routes <package>
# Prints how the edition is installed, one route per line; nothing when it
# isn't. Asks the package managers, never `command -v code`: on WSL that finds
# the Windows install, and on Arch it finds Code - OSS.
_vscode_routes() {
    local pkg="$1" app scope
    if [[ "${WORKBENCH_OS:-}" == "Mac" ]]; then
        app="$(_vscode_mac_app "${pkg}")"
        if command -v brew &>/dev/null && brew list --cask "$(_vscode_cask "${pkg}")" &>/dev/null; then
            echo "cask"
        elif [[ -d "/Applications/${app}" || -d "${HOME}/Applications/${app}" ]]; then
            echo "app"
        fi
        return 0
    fi

    if command -v rpm &>/dev/null && rpm -q "${pkg}" &>/dev/null; then
        echo "rpm"
    fi
    # shellcheck disable=SC2016 # ${Status} is dpkg-query's format field
    if command -v dpkg-query &>/dev/null \
        && [[ "$(dpkg-query -W -f='${Status}' "${pkg}" 2>/dev/null)" == *"ok installed"* ]]; then
        echo "deb"
    fi
    if command -v pacman &>/dev/null && pacman -Q "$(_vscode_arch_pkg "${pkg}")" &>/dev/null; then
        echo "arch"
    fi
    if command -v snap &>/dev/null && snap list "${pkg}" &>/dev/null; then
        echo "snap"
    fi
    if [[ "${pkg}" == "code" ]]; then
        for scope in $(_editors_flatpak_scope com.visualstudio.code); do
            echo "flatpak-${scope}"
        done
    fi
    return 0
}

# _vscode_dnf_repo
# Writes /etc/yum.repos.d/vscode.repo, the file name Microsoft documents, so a
# file made by following their page is replaced instead of joined by a second.
_vscode_dnf_repo() {
    local repo_dir="${_WB_TEST_SYSROOT:-}/etc/yum.repos.d" file
    if [[ -f "${repo_dir}/vscode.repo" ]] && ! grep -q '^# Managed by workbench' "${repo_dir}/vscode.repo"; then
        log_info "Replacing /etc/yum.repos.d/vscode.repo with one that pins Microsoft's key and allows only the VS Code packages"
    fi

    # Always both packages: the file is rewritten on every call, so naming one
    # edition would cut the other off from updates.
    _wb_dnf_vendor_repo \
        --id vscode \
        --name "Visual Studio Code" \
        --baseurl "${_VSCODE_RPM_URL}" \
        --key-url "${_VSCODE_KEY_URL}" \
        --fingerprint "${_VSCODE_KEY_FPR}" \
        --include code \
        --include code-insiders \
        || return 1

    for file in "${repo_dir}"/*.repo; do
        [[ -f "${file}" && "${file}" != "${repo_dir}/vscode.repo" ]] || continue
        if grep -q "^baseurl=.*packages\.microsoft\.com/yumrepos/vscode" "${file}"; then
            log_warn "${file#"${_WB_TEST_SYSROOT:-}"} also points at the VS Code repository. If you don't need it, remove it: sudo rm '${file#"${_WB_TEST_SYSROOT:-}"}'"
        fi
    done
    return 0
}

# _vscode_libssl3_present
# VS Code checks each extension's signature with a bundled program that loads
# OpenSSL 3 at run time, so the package manager doesn't know it's needed.
_vscode_libssl3_present() {
    if [[ "${WORKBENCH_DISTRO:-}" == "rhel" || "${WORKBENCH_DISTRO:-}" == "suse" ]]; then
        rpm -q --whatprovides 'libssl.so.3()(64bit)' &>/dev/null
        return
    fi
    [[ "$(PATH="${PATH}:/usr/sbin:/sbin" ldconfig -p 2>/dev/null)" == *"libssl.so.3 "* ]]
}

# _vscode_ensure_libssl3
# Checks for the library, not for a distro release (D140). Fedora 45 is the
# first Fedora without it. Never fails the install: the editor itself runs.
_vscode_ensure_libssl3() {
    _vscode_libssl3_present && return 0
    if [[ "${WORKBENCH_DISTRO:-}" == "rhel" ]] && command -v dnf &>/dev/null; then
        local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 0
        log_info "Installing the OpenSSL 3 library that VS Code needs to verify extensions"
        ${elevation_cmd} dnf install -y 'libssl.so.3()(64bit)' && return 0
    fi
    log_warn "OpenSSL 3 (libssl.so.3) was not found. Until it is installed, VS Code refuses every extension with \"Signature verification failed\"."
    return 0
}

_vscode_install_dnf() {
    local pkg="$1" elevation_cmd
    elevation_cmd="$(get-elevation-command)" || return 1
    _vscode_dnf_repo || return 1
    if command -v dnf &>/dev/null; then
        ${elevation_cmd} dnf install -y --refresh "${pkg}" || return 1
    else
        ${elevation_cmd} yum install -y "${pkg}" || return 1
    fi
}

_vscode_install_zypper() {
    local pkg="$1" elevation_cmd repo_alias
    elevation_cmd="$(get-elevation-command)" || return 1
    _wb_rpm_import_pinned_key "${_VSCODE_KEY_URL}" vscode "${_VSCODE_KEY_FPR}" >/dev/null || return 1

    repo_alias="$(zypper --quiet lr -u 2>/dev/null \
        | awk -F'|' '$NF ~ /packages\.microsoft\.com\/yumrepos\/vscode/ { gsub(/^ +| +$/, "", $2); print $2; exit }')"
    if [[ -z "${repo_alias}" ]]; then
        repo_alias="vscode"
        ${elevation_cmd} zypper addrepo --name "Visual Studio Code" --check "${_VSCODE_RPM_URL}" "${repo_alias}" || return 1
    fi
    ${elevation_cmd} zypper --non-interactive refresh "${repo_alias}" || return 1
    ${elevation_cmd} zypper --non-interactive install --from "${repo_alias}" "${pkg}"
}

# _vscode_apt_other_source
# Prints a source file, other than the two VS Code's own package writes, that
# already names the VS Code repository.
_vscode_apt_other_source() {
    local apt_dir="${_WB_TEST_SYSROOT:-}/etc/apt" file
    for file in "${apt_dir}/sources.list" "${apt_dir}"/sources.list.d/*.list "${apt_dir}"/sources.list.d/*.sources; do
        [[ -f "${file}" ]] || continue
        case "${file##*/}" in vscode.list|vscode.sources) continue ;; esac
        if grep -Eiq "^[[:space:]]*(deb[[:space:]].*|URIs:[[:space:]]*)${_VSCODE_APT_URL}/?([[:space:]]|\$)" "${file}"; then
            printf '%s\n' "${file#"${_WB_TEST_SYSROOT:-}"}"
            return 0
        fi
    done
    return 1
}

# _vscode_apt_repo
# VS Code's .deb writes its own source file and key when it is configured, and
# deletes them when an older version is removed. Answering its debconf question
# "no" leaves the repository to this function, under the same file name.
_vscode_apt_repo() {
    local elevation_cmd other sources_dir="${_WB_TEST_SYSROOT:-}/etc/apt/sources.list.d"
    elevation_cmd="$(get-elevation-command)" || return 1

    # apt refuses to run when two entries for one repository name different
    # keyrings, so never add a second.
    if other="$(_vscode_apt_other_source)"; then
        log_warn "${other} already adds the VS Code repository. Using it as it is; workbench has not checked its signing key."
        return 0
    fi

    _wb_apt_keyring_pinned "${_VSCODE_KEY_URL}" "${_VSCODE_APT_KEYRING}" "${_VSCODE_KEY_FPR}" || return 1

    if command -v debconf-set-selections &>/dev/null; then
        printf '%s\n' \
            "code code/add-microsoft-repo boolean false" \
            "code-insiders code-insiders/add-microsoft-repo boolean false" \
            | ${elevation_cmd} debconf-set-selections || return 1
    fi

    printf '%s\n' \
        "# Managed by workbench (D79): pinned local signing key." \
        "Types: deb" \
        "URIs: ${_VSCODE_APT_URL}" \
        "Suites: stable" \
        "Components: main" \
        "Architectures: $(dpkg --print-architecture)" \
        "Signed-By: ${_VSCODE_APT_KEYRING}" \
        | ${elevation_cmd} tee "${sources_dir}/vscode.sources" >/dev/null || return 1
    # The older one-line form of the same entry.
    ${elevation_cmd} rm -f "${sources_dir}/vscode.list"
}

# _vscode_apt_pin <package>
# Some distros (Pop!_OS) ship their own `code`. Prefer Microsoft's, only where
# that is the case. 990 beats the default 500 and, unlike the 9999 on
# Microsoft's page, never asks apt for a downgrade, which `-y` would refuse.
_vscode_apt_pin() {
    local pkg="$1" elevation_cmd others
    others="$(apt-cache madison "${pkg}" 2>/dev/null | awk '!/packages\.microsoft\.com/ && NF')"
    [[ -n "${others}" ]] || return 0
    elevation_cmd="$(get-elevation-command)" || return 1
    log_info "Another repository also provides ${pkg}; preferring Microsoft's"
    printf '%s\n' \
        "# Managed by workbench" \
        "Package: ${pkg}" \
        'Pin: origin "packages.microsoft.com"' \
        "Pin-Priority: 990" \
        | ${elevation_cmd} tee "${_WB_TEST_SYSROOT:-}/etc/apt/preferences.d/workbench-${pkg}" >/dev/null
}

_vscode_install_apt() {
    local pkg="$1" elevation_cmd
    elevation_cmd="$(get-elevation-command)" || return 1
    _vscode_apt_repo || return 1
    ${elevation_cmd} apt-get update || return 1
    _vscode_apt_pin "${pkg}" || return 1
    ${elevation_cmd} apt-get install -y "${pkg}"
}

# _vscode_install_arch <package>
# The package is in the AUR. Some Arch-based distros also carry it in a signed
# repository of their own; pacman -Si finds it only there.
_vscode_install_arch() {
    local arch_pkg elevation_cmd
    arch_pkg="$(_vscode_arch_pkg "$1")"
    if pacman -Si "${arch_pkg}" &>/dev/null; then
        elevation_cmd="$(get-elevation-command)" || return 1
        ${elevation_cmd} pacman -S --needed --noconfirm "${arch_pkg}"
        return
    fi
    if [[ "${WORKBENCH_ALLOW_AUR:-false}" != "true" ]]; then
        log_warn "$(_vscode_label "$1") on Arch comes only from the AUR, and AUR installs are off."
        log_warn "Install it yourself with: yay -S ${arch_pkg}"
        log_warn "Or set WORKBENCH_ALLOW_AUR=true in ~/.config/workbench/local/settings.sh and run this again."
        return 1
    fi
    command -v yay &>/dev/null || { log_error "yay is required to install ${arch_pkg} from the AUR"; return 1; }
    yay -S --needed --noconfirm "${arch_pkg}"
}

_vscode_fresh_install() {
    local pkg="$1"
    if [[ "${WORKBENCH_OS:-}" == "Mac" ]]; then
        command -v brew &>/dev/null || { _editors_brew_missing; return 1; }
        brew install --cask "$(_vscode_cask "${pkg}")"
        return
    fi
    _editors_refuse_wsl "$(_vscode_label "${pkg}")" && return 1
    case "${WORKBENCH_DISTRO:-}" in
        rhel)   _vscode_install_dnf "${pkg}" ;;
        debian) _vscode_install_apt "${pkg}" ;;
        suse)   _vscode_install_zypper "${pkg}" ;;
        arch)   _vscode_install_arch "${pkg}" ;;
        *)      log_error "$(_vscode_label "${pkg}"): unsupported distro (${WORKBENCH_DISTRO:-unknown})"; return 1 ;;
    esac
}

_vscode_update_route() {
    local pkg="$1" route="$2"
    case "${route}" in
        rpm)
            if [[ "${WORKBENCH_DISTRO:-}" == "suse" ]]; then
                _vscode_install_zypper "${pkg}"
            else
                _vscode_install_dnf "${pkg}"
            fi
            ;;
        deb)       _vscode_install_apt "${pkg}" ;;
        arch)      _vscode_install_arch "${pkg}" ;;
        cask)      brew upgrade --cask "$(_vscode_cask "${pkg}")" ;;
        flatpak-*) flatpak update -y "--${route#flatpak-}" com.visualstudio.code ;;
        snap|app)  log_info "$(_vscode_label "${pkg}") (${route}) updates itself; nothing to do" ;;
    esac
}

_vscode_install() {
    local pkg="$1" label routes route failed=0
    label="$(_vscode_label "${pkg}")"
    log_info "Installing or updating ${label}..."

    routes="$(_vscode_routes "${pkg}")"
    if [[ -z "${routes}" ]]; then
        _vscode_fresh_install "${pkg}" || { log_error "${label}: install failed"; return 1; }
    else
        # Route names are single words, so splitting the list is safe.
        # shellcheck disable=SC2086
        set -- ${routes}
        [[ $# -gt 1 ]] && log_warn "${label} is installed $# ways ($*). Updating each; remove the ones you don't use."
        for route in "$@"; do
            _vscode_update_route "${pkg}" "${route}" || failed=1
        done
        [[ "${failed}" -eq 0 ]] || { log_error "${label}: update failed"; return 1; }
    fi

    [[ "${WORKBENCH_OS:-}" == "Linux" ]] && _vscode_ensure_libssl3
    log_info "${label} is ready. Start it with: ${pkg}"
}

install-vscode()            { _vscode_install code; }
installed-vscode()          { [[ -n "$(_vscode_routes code)" ]]; }
install-vscode-insiders()   { _vscode_install code-insiders; }
installed-vscode-insiders() { [[ -n "$(_vscode_routes code-insiders)" ]]; }

# ── Zed ───────────────────────────────────────────────────────────────────────
# Linux installs the release archive from GitHub into ~/.local/zed.app, the
# layout Zed's own script uses, so Zed's built-in updater keeps working. The
# script itself is never run: it checks nothing it downloads.

_ZED_FLATPAK_ID="dev.zed.Zed"

# _zed_routes — how Zed is installed, one route per line. Never trusts a `zed`
# on PATH: OpenZFS installs its event daemon under that name, and Arch names
# the editor's command zeditor.
_zed_routes() {
    local scope
    if command -v brew &>/dev/null && brew list --cask zed &>/dev/null; then
        echo "cask"
    elif [[ "${WORKBENCH_OS:-}" == "Mac" && ( -d "/Applications/Zed.app" || -d "${HOME}/Applications/Zed.app" ) ]]; then
        echo "app"
    fi
    [[ "${WORKBENCH_OS:-}" == "Mac" ]] && return 0

    [[ -x "${HOME}/.local/zed.app/bin/zed" ]] && echo "release"
    if command -v pacman &>/dev/null && pacman -Q zed &>/dev/null; then
        echo "pacman"
    fi
    if command -v rpm &>/dev/null && rpm -q zed &>/dev/null; then
        echo "rpm"
    fi
    for scope in $(_editors_flatpak_scope "${_ZED_FLATPAK_ID}"); do
        echo "flatpak-${scope}"
    done
    return 0
}

# _zed_installed_version — e.g. 1.31.0, from "Zed 1.31.0 ..."; empty if unknown.
_zed_installed_version() {
    "${HOME}/.local/zed.app/bin/zed" --version 2>/dev/null \
        | awk 'NR == 1 { for (i = 1; i <= NF; i++) if ($i ~ /^v?[0-9]+\.[0-9]+/) { sub(/^v/, "", $i); print $i; exit } }'
}

# _zed_link_and_desktop — the command, menu entry and icon for ~/.local/zed.app.
_zed_link_and_desktop() {
    local app="${HOME}/.local/zed.app" link="${HOME}/.local/bin/zed"
    local entry="${HOME}/.local/share/applications/${_ZED_FLATPAK_ID}.desktop"

    mkdir -p "${HOME}/.local/bin" "${HOME}/.local/share/applications" || return 1
    if [[ -e "${link}" || -L "${link}" ]] && [[ "$(readlink "${link}")" != "${app}/bin/zed" ]]; then
        log_warn "${link} is not Zed's; leaving it. Start Zed with: ${app}/bin/zed"
    else
        ln -sfn "${app}/bin/zed" "${link}" || return 1
    fi

    if [[ -f "${app}/share/applications/${_ZED_FLATPAK_ID}.desktop" ]]; then
        sed -e "s|Icon=zed|Icon=${app}/share/icons/hicolor/512x512/apps/zed.png|g" \
            -e "s|Exec=zed|Exec=${app}/bin/zed|g" \
            "${app}/share/applications/${_ZED_FLATPAK_ID}.desktop" > "${entry}" || return 1
    else
        log_warn "Zed's archive has no desktop entry; it will not appear in the application menu"
    fi
}

_zed_install_release() {
    local arch api_response tag url digest have newest stage missing
    local app="${HOME}/.local/zed.app"
    case "${WORKBENCH_ARCH:-}" in
        x86_64|amd64)  arch="x86_64" ;;
        aarch64|arm64) arch="aarch64" ;;
        *) log_error "Zed: unsupported architecture ${WORKBENCH_ARCH:-unknown}"; return 1 ;;
    esac
    command -v tar &>/dev/null || { log_error "tar is required"; return 1; }

    api_response="$(curl -fsS https://api.github.com/repos/zed-industries/zed/releases/latest)" \
        || { log_error "Zed: could not query the latest release (network or GitHub API rate limit)"; return 1; }
    tag="$(printf '%s' "${api_response}" | grep -Eo '"tag_name": *"[^"]+"' | head -1 | sed -E 's/.*"([^"]+)"$/\1/')"
    [[ -n "${tag}" ]] || { log_error "Zed: could not determine the latest version"; return 1; }

    # Zed updates itself, so the installed copy is often current already.
    have="$(_zed_installed_version)"
    if [[ -n "${have}" ]]; then
        newest="$(printf '%s\n' "${have}" "${tag#v}" | sort -V | tail -1)"
        if [[ "${newest}" == "${have}" ]]; then
            log_info "Zed ${have} is up to date"
            _zed_link_and_desktop
            return
        fi
    fi

    url="$(_wb_gh_release_asset_url "${api_response}" "/zed-linux-${arch}\.tar\.gz$")"
    [[ -n "${url}" ]] || { log_error "Zed: no Linux ${arch} archive in ${tag}"; return 1; }
    digest="$(_wb_gh_asset_digest "${api_response}" "${url}")"
    [[ -n "${digest}" ]] || { log_error "Zed: no published SHA-256 for ${url##*/} — refusing to install"; return 1; }

    # Staged beside the target, so the swap below is a rename.
    mkdir -p "${HOME}/.local" || return 1
    stage="$(mktemp -d "${HOME}/.local/.zed-install.XXXXXX")" || return 1
    if ! _wb_fetch_verified "${url}" "${stage}/zed.tar.gz" "${digest}" \
        || ! tar -xzf "${stage}/zed.tar.gz" -C "${stage}" \
        || [[ ! -x "${stage}/zed.app/bin/zed" ]]; then
        log_error "Zed: download or extraction failed; nothing was changed"
        rm -rf "${stage}"
        return 1
    fi

    if [[ -e "${app}" ]] && ! mv "${app}" "${stage}/previous"; then
        log_error "Zed: could not move ${app} aside; nothing was changed"
        rm -rf "${stage}"
        return 1
    fi
    if ! mv "${stage}/zed.app" "${app}"; then
        [[ -e "${stage}/previous" ]] && mv "${stage}/previous" "${app}"
        log_error "Zed: could not install to ${app}; the previous version was put back"
        rm -rf "${stage}"
        return 1
    fi
    rm -rf "${stage}"
    _zed_link_and_desktop || return 1

    if [[ -f "${app}/libexec/zed-editor" ]] && command -v ldd &>/dev/null; then
        missing="$(ldd "${app}/libexec/zed-editor" 2>/dev/null | awk '/=> not found/ { print $1 }')"
        [[ -n "${missing}" ]] && log_warn "Zed needs libraries this system doesn't have: $(printf '%s' "${missing}" | tr '\n' ' ')"
    fi
    case ":${PATH}:" in
        *":${HOME}/.local/bin:"*) ;;
        *) log_warn "${HOME}/.local/bin is not on PATH" ;;
    esac
    log_info "Zed ${tag#v} installed to ${app}"
}

_zed_fresh_install() {
    local elevation_cmd
    if [[ "${WORKBENCH_OS:-}" == "Mac" ]]; then
        command -v brew &>/dev/null || { _editors_brew_missing; return 1; }
        brew install --cask zed
        return
    fi
    _editors_refuse_wsl "Zed" && return 1
    if [[ "${WORKBENCH_DISTRO:-}" == "arch" ]]; then
        elevation_cmd="$(get-elevation-command)" || return 1
        ${elevation_cmd} pacman -S --needed --noconfirm zed
        return
    fi
    _zed_install_release
}

_zed_update_route() {
    local elevation_cmd
    case "$1" in
        release)   _zed_install_release ;;
        cask)      brew upgrade --cask zed ;;
        pacman)
            elevation_cmd="$(get-elevation-command)" || return 1
            ${elevation_cmd} pacman -S --needed --noconfirm zed
            ;;
        flatpak-*) flatpak update -y "--${1#flatpak-}" "${_ZED_FLATPAK_ID}" ;;
        rpm)       log_info "Zed is installed from an rpm repository workbench does not manage. Update it with: sudo dnf upgrade zed" ;;
        app)       log_info "Zed updates itself; nothing to do" ;;
    esac
}

install-zed() {
    local routes route failed=0
    log_info "Installing or updating Zed..."
    routes="$(_zed_routes)"
    if [[ -z "${routes}" ]]; then
        _zed_fresh_install || { log_error "Zed: install failed"; return 1; }
        return 0
    fi
    # shellcheck disable=SC2086 # single-word route names
    set -- ${routes}
    [[ $# -gt 1 ]] && log_warn "Zed is installed $# ways ($*). Updating each; remove the ones you don't use."
    for route in "$@"; do
        _zed_update_route "${route}" || failed=1
    done
    [[ "${failed}" -eq 0 ]] || { log_error "Zed: update failed"; return 1; }
}

installed-zed() { [[ -n "$(_zed_routes)" ]]; }
