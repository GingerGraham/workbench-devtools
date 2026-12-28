# Reference

Every function, installer, setting and file this module provides. Functions link to the page that explains them. Installers are explained here in full.

## Functions

| Function | What it does | Explained in |
|---|---|---|
| `open-workspace [context] [provider] [name]` | Lists or opens a VS Code `*.code-workspace` file by Context, Provider and name. Defined while an editor is installed. | [Workspaces](workspaces.md#open-workspace) |
| `get-go-version` | Prints the Go version, and sets `GO_VERSION`. Defined while `go` is installed. | [Languages](languages.md#go) |
| `list-edit-releases` | Prints the ten most recent Microsoft Edit release tags. See below. | [Installers](#edit) |
| `mise-pin [<version>\|--current\|--show]` | Keeps mise on one release: pick one, name one, or pin the one that is installed. | [mise-pin and mise-unpin](#mise-pin-and-mise-unpin) |
| `mise-unpin` | Removes the pin, so mise follows releases again. | [mise-pin and mise-unpin](#mise-pin-and-mise-unpin) |
| `get-devtools-functions` | Lists the functions and aliases this module defines. | |
| `nvm`, `node`, `npm`, `npx` | Stand-ins that load nvm on first use. Defined only while `nvm.sh` exists in `NVM_DIR` and nvm is not already loaded. | [Languages](languages.md#node-and-nvm) |

This module defines no aliases. `wb functions` shows everything above and lists the commands that are waiting for a tool.

### `list-edit-releases`

Prints up to ten release tags of Microsoft Edit, newest first, one per line. Use one as the value of `EDIT_VERSION`. It asks GitHub's API without signing in, so it can fail when you have made many requests recently. A failed request prints the error and nothing else.

```sh
list-edit-releases
EDIT_VERSION=v2.0.0 wb tools install edit
```

### mise-pin and mise-unpin

Keep mise on one release, without remembering a variable.

| Command | What it does |
|---|---|
| `mise-pin` | On a terminal, shows a numbered list of recent mise releases. Pins the one you pick and installs it. |
| `mise-pin <version>` | Pins that release, such as `2026.12.0` or `v2026.12.0`, and installs it. The release must exist on GitHub, and nothing is written if it does not. |
| `mise-pin --current` | Pins the version that is installed now. Downloads nothing. |
| `mise-pin --show` | Prints the pin, where it is stored, the installed version, and whether `mise self-update` is refused. Makes no request. |
| `mise-unpin` | Removes the pin. The installed mise is not changed. mise follows releases again from the next `wb tools upgrade mise` or `mise self-update`. |

Without a terminal, bare `mise-pin` prints its usage and the five newest releases instead, and returns 2.

A pin holds against all three ways mise can move:

1. `wb tools upgrade mise`, and `upgrade all`, keep installing the pinned release.
2. `mise self-update` refuses, and prints a message that names the pin and `mise-unpin`.
3. mise's automatic updates (the `self_update.auto` setting) are skipped for the same reason.

A pin can go backwards. It installs exactly the release you name, an older one included, and skips the 24-hour release-age delay. When a newer mise is installed and you are at a terminal, `mise-pin` asks before replacing it. If the install fails, the pin goes back to what it was.

`mise self-update --force` still gets past a pin. mise documents the file that stops self-update as "do not update by default", not as a block. A plain `mise self-update` and the automatic updates respect it, in any program that runs mise, not only in workbench shells.

A pin needs workbench's own install of mise, `~/.local/bin/mise`. Homebrew and pacman cannot install a chosen version, so `mise-pin` refuses when one of them owns mise, and so does `wb tools install mise` while a pin is set. A mise installed some other way is refused too. To switch, remove that mise, then run `mise-pin <version>`: `brew uninstall mise`, or `sudo pacman -R mise`.

The pin is the line `export WORKBENCH_MISE_VERSION="v2026.12.0"` in `~/.config/workbench/local/overrides/devtools.sh`. If `settings.sh` sets `WORKBENCH_MISE_VERSION`, that wins, so `mise-pin` and `mise-unpin` change nothing and print the file and line to edit.

## Installers

Run installers with `wb tools install <name>`. Running the command again upgrades the tool. `wb tools list --status` shows which are installed. [Commands](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/commands.md#wb-tools) in the core guide explains `wb tools`.

Installers take no arguments. Options are environment variables, set for one command or in `settings.sh`.

| Installer | Installs | Verification |
|---|---|---|
| [`nvm`](#nvm) | nvm, then the current LTS Node as the default | **Unverified.** nvm's own install script is not checked. |
| [`edit`](#edit) | Microsoft Edit, a terminal text editor, as `~/.local/bin/edit` | **Checked** against the SHA-256 GitHub publishes. |
| [`jq`](#jq) | jq, a JSON processor | A distro package, or Homebrew. The fallback download is **checked**. |
| [`uv`](#uv) | uv and `uvx`, a Python package and project manager | A distro package on Fedora, or Homebrew. The download is **checked**. |
| [`mise`](#mise) | mise, a tool version manager and task runner, as `~/.local/bin/mise` | Homebrew or pacman, or the release download, **signed**. |
| [`snapd`](#snapd) | snapd, the Snap package service | A distro package. Nothing is downloaded, except on Arch with `WORKBENCH_ALLOW_AUR`. |
| [`vscode`](#vscode-and-vscode-insiders) | Visual Studio Code | A signed package from Microsoft's repository, Homebrew, or the AUR (**unverified**). |
| [`vscode-insiders`](#vscode-and-vscode-insiders) | Visual Studio Code Insiders | As `vscode`. |
| [`zed`](#zed) | The Zed editor | pacman or Homebrew, or the release download, **checked**. |

"Unverified" means that nothing checks the content you download. "Checked" means the file is compared with a SHA-256 digest published by its project or by GitHub, and the installer stops if there is no digest to compare with.

A checked download proves the file you got is the one that was published for that release. It was not corrupted or changed on the way. It does not prove the project's release is trustworthy: a release published with bad content would have a matching digest.

"Signed" means the project signs its checksums file with its release key, and workbench carries a fixed copy of that key. The download is proven to be the one the project published, even if GitHub's copy was changed. It still does not prove the release is trustworthy: the project signs whatever it releases.

Packages that these installers add from your distro are installed as root, through `sudo`, or `run0` where `sudo` is not available to you. Nothing else here runs as root except what `snapd` lists below, and the repository files and keys that the VS Code installers write.

### nvm

```sh
wb tools install nvm
```

- **Source.** nvm's own `install.sh`, from the latest nvm release on GitHub, run with `bash`. It is **unverified**: nothing checks its content. If GitHub's API cannot be asked for the latest release, the installer warns and uses release `v0.40.5`.
- **Where.** `NVM_DIR` if it is set. Otherwise `${XDG_CONFIG_HOME}/nvm` if `XDG_CONFIG_HOME` is set and that folder exists, which is where nvm's own installer puts it. Otherwise `~/.nvm`. `wb` runs as a child of your shell and only sees `NVM_DIR` if your startup file exports it. A startup file that sets it without `export` leaves it unset here.
- **Your shell profile.** nvm's script appends lines that load nvm to a shell profile file. It picks the file from your `SHELL`: `~/.bashrc` or `~/.bash_profile` for bash, `~/.zshrc` or `~/.zprofile` for zsh, otherwise the first of `~/.profile`, `~/.bashrc`, `~/.bash_profile`, `~/.zprofile` and `~/.zshrc` that exists. It adds nothing if a line mentioning `/nvm.sh` is already there. Workbench runs the script unchanged and does not remove what it adds. Those lines load nvm in every shell, which turns off [lazy loading](languages.md#lazy-loading). To stop the script touching your profile, run `PROFILE=/dev/null wb tools install nvm`, which is nvm's own setting. Otherwise, delete the lines afterwards if you want lazy loading.
- **Node.** When no nvm-managed Node is in use, it installs the latest LTS and makes `lts/*` the default. When nvm already manages a Node, it keeps that one, and sets it as the default only if there is no default yet. Node itself is downloaded by nvm, not by workbench, and workbench does not check it.
- **A Node that will not start.** The official Node binaries need `libatomic` and `libstdc++`, which minimal images such as Fedora's WSL image, `fedora:latest`, `debian:stable` and `ubuntu:latest` do not have. The installer runs Node. If it fails only because a shared library is missing, it installs the package that provides it (`libatomic` or `libstdc++` on Fedora and Arch, `libatomic1` or `libstdc++6` on Debian, Ubuntu and openSUSE), as root, and tries again, up to three times. Any other failure stops the install with the loader's own message. Running `wb tools upgrade nvm` repairs a host that is already in this state.
- **A system Node.** If a Node that was not installed by nvm is found, the installer says so and explains that it can shadow nvm's versions in non-login contexts. Run from a terminal, it asks `[y/N]` whether to remove the system `nodejs` and `npm` with your package manager, as root. The default is no. It warns that removal may also remove packages that depend on them. Without a terminal, it leaves the system Node alone.
- **Afterwards.** It prints the Node and npm versions and the most common nvm commands.

### edit

```sh
wb tools install edit
EDIT_VERSION=v2.0.0 wb tools install edit
```

- **Source.** The release archive from Microsoft's `edit` repository on GitHub, for Linux or macOS on x86-64 or ARM.
- **Verification.** **Checked** against the SHA-256 digest GitHub publishes for the archive. If GitHub publishes no digest for it, the installer refuses to install.
- **Where.** `~/.local/bin/edit`. Not root.
- **`EDIT_VERSION`.** Installs that release instead of the latest. It must look like a version, such as `v2.0.0` or `2.0.0`. Anything else, such as `latest`, is refused before any request is made. A version that looks right but has no release fails with a message that the release was not found. `list-edit-releases` shows real tags.

### jq

```sh
wb tools install jq
```

- **Linux.** On Fedora and other RHEL-family hosts: `dnf install jq`, or `yum` where there is no `dnf`. On Debian and Ubuntu: `apt-get update`, then `apt-get install jq`. On openSUSE: `zypper install jq`. On Arch: `pacman -S jq`. All as root.
- **Fallback.** On a distro it does not know, or when the package install fails, it downloads the `jq` binary from jq's GitHub release into `~/.local/bin/jq`. The binary is **checked** against the SHA-256 GitHub publishes for it, or, when GitHub publishes none, against the `sha256sum.txt` that the jq project publishes for that release. If neither gives a digest, it refuses to install. The fallback exists for Linux on x86-64 and ARM.
- **macOS.** `brew install jq`, or `brew upgrade jq` if it is installed. Without Homebrew, it stops and says how to get it: `wb tools install brew` when workbench-distro is installed, otherwise the Homebrew website. There is no download fallback on macOS.
- **After.** It warns if `jq` is not on `PATH`, usually because `~/.local/bin` is not.

### uv

```sh
wb tools install uv
```

- **Fedora.** `dnf install uv`, as root, from Fedora's own repositories. If that fails, it warns and continues with the download.
- **macOS with Homebrew.** `brew install uv`, or `brew upgrade uv` if it is installed.
- **Everything else.** The release archive from uv's GitHub releases, **checked** against the `.sha256` file published beside it. If the digest cannot be read, it refuses to install. It installs `uv` and `uvx` into `~/.local/bin`, not as root.
- **Never astral's install script.** That script is run by piping a download into a shell, so there is nothing to check first.

The `.sha256` file comes from the same release page as the archive, so the same limits apply as for any checked download.

### mise

```sh
wb tools install mise
MISE_VERSION=v2026.12.0 wb tools install mise
```

- **Routes, in this order.**
  - A `~/.local/bin/mise` that exists is upgraded in place, from the release. That is where mise's own script puts it, so a host that used the script moves to the verified route.
  - Another `mise` on `PATH` that Homebrew owns is upgraded with `brew upgrade mise`. One that pacman owns is upgraded with `pacman -S --needed --noconfirm mise`.
  - Any other `mise` on `PATH` (a COPR or apt package, `cargo`, `npm`) is left alone. The installer prints its path and says its own package manager updates it. To move to workbench's install, remove it, then run `wb tools install mise`.
  - With no mise: `brew install mise` on macOS with Homebrew, `pacman -S --needed --noconfirm mise` on Arch, and the release download everywhere else.
- **`WORKBENCH_MISE_ROUTE`.** `auto` (the default) or `release`. `release` skips Homebrew and pacman for a new install, for example on macOS to get the official binary that mise's own documentation recommends over Homebrew's build.
- **The release route.** It downloads from `github.com` only. It reads the release's `SHASUMS256.asc`, which mise signs with its release key, and checks the signature with `gpg` against a copy of that key held in the installer, in a temporary keyring. Your own keyring is never read or written. The hash it compares the archive with comes from the text `gpg` verified. If GitHub's own digest for the archive is present, it must agree. **Signed**, as defined above.
- **`gpg` is required.** Without it the release route stops and says to install the `gnupg` package. It does not fall back to an unchecked download.
- **Never mise's install script.** That script is run by piping a download into a shell, so nothing is checked first. This installer never runs it, not even as a fallback.
- **Where.** `~/.local/bin/mise`, and the man page at `~/.local/share/man/man1/mise.1` when the archive has one. Not root. The new file is put in place with a rename, so replacing a running mise is safe.
- **Which release.** Unpinned, it installs the newest stable release that has been public for at least `WORKBENCH_MISE_MIN_RELEASE_AGE_HOURS` (24 by default), as `mise self-update` does, and never installs an older one than you have. `MISE_VERSION=v2026.12.0` installs exactly that release for one command, an older one included, and skips the delay. `WORKBENCH_MISE_VERSION` is the standing form of the same thing: see [mise-pin](#mise-pin-and-mise-unpin). When both are set, `MISE_VERSION` wins.
- **A pin and a package manager.** `MISE_VERSION` alone with a Homebrew- or pacman-owned mise is ignored, and the log says so, because they install their own version. A pin refuses instead, with the switch instructions.
- **`mise self-update`.** It works on a mise from the release route, and it checks signatures itself. A mise from a package manager updates through that package manager. While a pin is set, `mise self-update` refuses.
- **Afterwards.** It tells you to open a new shell or run `wb reload` to activate mise, lists the three activation settings, and says what `mise doctor` reports for each. See [Languages](languages.md#activation) for how it is activated and [non-interactive shells](languages.md#non-interactive-shells-and-programs) for scripts, cron and editors.

What the signature does not prove: that a mise release is itself safe.

### snapd

```sh
wb tools install snapd
```

Linux only. It installs the Snap service, switches it on and prepares classic confinement. If `snap` is already on `PATH`, the package install is skipped and the rest still runs.

| Distro | What happens |
|---|---|
| Fedora, RHEL and similar | Installs `epel-release` first (a failure there is ignored), then `snapd`, as root, with `dnf` or `yum`. This **enables the EPEL repository**, which is where snapd comes from on these hosts. |
| Debian, Ubuntu | `apt-get update`, then `apt-get install snapd`, as root. |
| openSUSE | You add the `snappy` repository first. The installer does not add it. If it is missing, it stops and prints the exact `zypper addrepo` and `zypper refresh` commands for your release (Tumbleweed or Leap). Run them, accept the key, then run the installer again. |
| Arch | snapd is only in the AUR, so it is off by default. See below. |

**Why openSUSE is left to you.** There is no pinned key for the `snappy` repository. Importing whatever key it serves would make that key trusted for every package on the host. Adding the repository yourself means you decide to trust it. The official guide is at [snapcraft.io/docs/installing-snap-on-opensuse](https://snapcraft.io/docs/installing-snap-on-opensuse).

**Why Arch is opt-in.** An AUR package is an unreviewed build script, run as you, and then installed as root. Set `WORKBENCH_ALLOW_AUR=true` in `settings.sh` to let the installer build it, with `yay` if you have it, or by cloning the package from the AUR and running `makepkg -si --noconfirm` (this needs `git`). Without the setting, the installer prints the commands for you to run yourself and stops:

```sh
yay -S snapd
# or: git clone https://aur.archlinux.org/snapd.git && cd snapd && makepkg -si
```

After the package, as root:

1. **The service.** If systemd reports itself as running, it enables and starts `snapd.socket` unless it is already enabled. On openSUSE Tumbleweed it also enables `snapd.apparmor`. If systemd does not report `running`, which includes a system with any failed unit, it skips this and tells you to start `snapd.socket` yourself.
2. **Classic confinement.** It creates a `/snap` symlink to `/var/lib/snapd/snap` if `/snap` does not exist.
3. **Afterwards.** It prints the snapd version and says you may need to log out and back in for `PATH` to update.

### vscode and vscode-insiders

```sh
wb tools install vscode
wb tools install vscode-insiders
```

- **Seen as installed** when a package manager has it: the `code` or `code-insiders` rpm or deb package, the AUR package, a snap, the `com.visualstudio.code` Flatpak (stable), a Homebrew cask, or the macOS app. A `code` on `PATH` is not enough: on WSL it is the Windows install, and on Arch it can be Code - OSS.
- **Routes, repositories and files.** See [Code editors](editors.md).
- **`WORKBENCH_ALLOW_AUR`.** Needed on Arch unless your distro's repositories carry the package.

### zed

```sh
wb tools install zed
```

- **Seen as installed** when `~/.local/zed.app` exists, or pacman, rpm, Flatpak or Homebrew has it, or the macOS app is there. A `zed` on `PATH` is not enough: OpenZFS has a program of that name.
- **Routes, checks and files.** See [Code editors](editors.md).

## Settings

Settings for this module go in `settings.sh` (`wb settings edit`). The module also ships a commented list of its settings, which `wb settings edit devtools` opens. A value in `settings.sh` wins over one there. A setting that is only read by one command can instead be put in front of that command.

| Name | Default | Effect | Where to set it |
|---|---|---|---|
| `WORKBENCH_WORKSPACE_EDITOR` | unset | The command `open-workspace` opens files with. Unset, it uses `code`, then `code-insiders`. See [Workspaces](workspaces.md#choosing-the-editor). | `settings.sh`, or before the command |
| `WORKBENCH_WORKSPACES_EXTRA_DIRS` | empty | Extra folders to search for workspaces, separated by colons. See [Workspaces](workspaces.md#workspaces-kept-elsewhere). | `settings.sh` |
| `WORKBENCH_PYTHON_MANAGER` | `auto` | `auto`, `uv`, `pyenv` or `both`. Read only when you call `_dotfiles_init_python_manager` yourself. See [Languages](languages.md#python). | `settings.sh` |
| `NVM_DIR` | `~/.nvm` | Where nvm lives. The shell wiring reads it. The installer also tries `${XDG_CONFIG_HOME}/nvm`. | Your startup file, exported |
| `EDIT_VERSION` | the latest release | The Microsoft Edit release `wb tools install edit` installs. | Before the command |
| `MISE_VERSION` | the newest release old enough | The mise release `wb tools install mise` installs, once. See [mise](#mise). | Before the command |
| `WORKBENCH_MISE_VERSION` | unset | Pins mise to one release. Written by `mise-pin`. See [mise-pin and mise-unpin](#mise-pin-and-mise-unpin). | The devtools overrides file (`mise-pin` writes it), or `settings.sh`, which wins |
| `WORKBENCH_MISE_MIN_RELEASE_AGE_HOURS` | `24` | Hours a mise release must be public before an unpinned install takes it. `0` takes the newest. | `settings.sh` or before the command |
| `WORKBENCH_MISE_ROUTE` | `auto` | `auto` or `release`. `release` installs mise from its signed release even where Homebrew or pacman could. | `settings.sh` or before the command |
| `WORKBENCH_MISE_ACTIVATE` | `shims` | `shims`, `full` or `off`. How new shells activate mise. A non-interactive shell always gets `shims`. See [Languages](languages.md#activation), and [non-interactive shells](languages.md#non-interactive-shells-and-programs) for scripts, cron and editors. | `settings.sh` |
| `WORKBENCH_ALLOW_AUR` | `false` | Lets `wb tools install snapd` build snapd from the AUR on Arch. Off because an AUR package is an unreviewed build script. | `settings.sh` |
| `TENV_AUTO_INSTALL` | unset | Not set by this module. Set it to `true` for tenv to install missing versions. | `settings.sh` |
| `XDG_CACHE_HOME` | `~/.cache` | Where the uv completion cache goes, in `workbench/completions/`. | Your environment |

### Variables the module sets

| Name | When | Value |
|---|---|---|
| `GOPATH` | `~/go` exists | `~/go` |
| `PYENV_ROOT` | `~/.pyenv` exists | `~/.pyenv` |
| `NVM_DIR` | Always | Its existing value, or `~/.nvm` |
| `GO_VERSION` | `go` is installed | The Go version, such as `1.26.5` |
| `UV_TOOL_BIN_DIR` | Only after you call `_dotfiles_init_python_manager`, and `uv` is installed | `~/.local/bin` |

## Files

| File or folder | Who owns it | Does an update touch it? |
|---|---|---|
| The module's shell files | workbench, loaded at shell start | Yes. Do not edit them. |
| `~/.config/workbench/local/settings.sh` | You | No |
| `~/.config/workbench/local/overrides/devtools.sh` | You. Deployed once, as a commented list of this module's settings. `mise-pin` writes its pin line here. | No. Never changed after it is created. |
| `~/.cache/workbench/completions/uv.<shell>.<version>.sh` | The module. Deleted when uv's version changes. | Regenerated. Safe to delete. |
| `~/.local/bin/mise`, and `~/.local/share/man/man1/mise.1` | The `mise` installer. A rerun or `mise self-update` replaces them. | Only by running the installer, or `mise self-update` |
| `~/.local/lib/mise/mise-self-update-instructions.toml` | The `mise` installer, while mise is pinned. `mise-unpin` removes it, and only a file workbench wrote. | Rewritten by each `wb tools install mise` |
| `~/.cache/workbench/completions/mise.<shell>.sh` | The module. Regenerated when the `mise` program changes. | Regenerated. Safe to delete. |
| `~/.local/share/mise`, `~/.config/mise` | mise. Workbench never touches them. | No |
| `~/.local/bin/edit`, `jq` (fallback only), `uv`, `uvx` | The installers, so a rerun replaces them | Only by running the installer again |
| `~/.local/zed.app`, `~/.local/bin/zed`, `~/.local/share/applications/dev.zed.Zed.desktop` | The `zed` installer on Linux, and Zed's own updater | By running the installer, or by Zed |
| Repository files and keys under `/etc` | The VS Code installers. [Code editors](editors.md#files-and-how-to-undo-them) lists them. | Only by running the installer again |
| `~/.nvm`, or your `NVM_DIR` | nvm | Only by `wb tools upgrade nvm` and nvm's own commands |
| Lines added to your shell profile | nvm's install script, then you | No. See [nvm](#nvm). |
| `/snap`, and the `snapd` services | The `snapd` installer | Only by running it again |

Removing the module (`wb remove devtools`) does not uninstall anything the installers added, and does not touch your `settings.sh`. To uninstall mise, run `mise implode --dry-run` to see what it would remove, then `mise implode`.

## Related

- [Languages](languages.md) and [Workspaces](workspaces.md): the concepts behind these entries.
- [Upgrading](upgrading.md): changes since earlier versions.
