# Code editors

`workbench-devtools` installs and updates VS Code, VS Code Insiders and Zed on Linux and macOS.

```sh
wb tools install vscode
wb tools install vscode-insiders
wb tools install zed
```

Run the same command again, or `wb tools upgrade <name>`, to update.

An editor you already have is updated the way it was installed. It is never replaced, and no second copy is added. If it is installed more than one way, each one is updated and you are told to remove the ones you don't use.

## Where each editor comes from

| Platform | VS Code and Insiders | Zed |
|---|---|---|
| Fedora, RHEL and similar | Microsoft's dnf repository | The release archive from GitHub |
| Debian, Ubuntu | Microsoft's apt repository | The release archive from GitHub |
| openSUSE | Microsoft's zypper repository | The release archive from GitHub |
| Arch | The AUR, or a repository your distro provides | pacman |
| macOS | Homebrew casks | Homebrew cask |

Other installs that are already there are recognised. VS Code: snap, Flatpak (stable only), and a macOS app installed by hand. Zed: Flatpak, rpm, Homebrew on Linux, and a macOS app.

On Arch, the VS Code packages are only in the AUR unless your distro carries them. An AUR package is an unreviewed build script, run as you, and then installed as root. Set `WORKBENCH_ALLOW_AUR=true` in `settings.sh` to let the installer use `yay`. Without it, the installer prints the command and stops.

Microsoft's repository can be up to three hours behind a release.

## What is checked

- **dnf, apt and zypper.** The packages are signed, and checked against Microsoft's key. Workbench carries that key's fingerprint and refuses any other. Where another file on your system already adds the VS Code repository with apt, workbench uses it as it is and does not check its key.
- **Zed on Linux.** The archive is compared with the SHA-256 that GitHub publishes. Without one, nothing is installed. Zed's install script is never run.
- **Homebrew, pacman and Flathub.** Whatever they check themselves.

## Fedora 45 and extension signatures

VS Code checks each extension's signature with a program that needs OpenSSL 3. Fedora 45 has OpenSSL 4 and does not include the older library by default, so every extension fails with "Signature verification failed".

After installing or updating VS Code on Linux, workbench looks for `libssl.so.3`. On Fedora and similar it installs it with dnf if it is missing. Elsewhere it warns you.

## WSL

A new install is refused on WSL. Install the editor on Windows and connect it to your distro. See [VS Code in WSL](https://code.visualstudio.com/docs/remote/wsl).

## Stable and Insiders together

They install side by side, as `code` and `code-insiders`.

`open-workspace` uses `code` unless you set `WORKBENCH_WORKSPACE_EDITOR`. See [Workspaces](https://github.com/GingerGraham/workbench-devtools/blob/main/docs/workspaces.md).

With `workbench-shell`, `code` stays stable VS Code, and runs Insiders only where stable is not installed.

## Zed

Zed needs a GPU with Vulkan support, and updates itself. `wb tools upgrade zed` downloads nothing when your copy is current, and never downgrades it.

OpenZFS has a program that is also called `zed`. Workbench does not mistake it for the editor.

## Files, and how to undo them

`wb remove devtools` leaves the editors and these files in place.

| Where | Files |
|---|---|
| dnf | `/etc/yum.repos.d/vscode.repo`, `/etc/pki/rpm-gpg/RPM-GPG-KEY-workbench-vscode` |
| apt | `/etc/apt/sources.list.d/vscode.sources`, `/etc/apt/keyrings/workbench-vscode.gpg`, and `/etc/apt/preferences.d/workbench-code` (or `-code-insiders`) where another repository also has the package |
| zypper | A repository named `vscode`, `/etc/pki/rpm-gpg/RPM-GPG-KEY-workbench-vscode` |
| Zed on Linux | `~/.local/zed.app`, `~/.local/bin/zed`, `~/.local/share/applications/dev.zed.Zed.desktop` |

To undo, remove the editor's package with your package manager, then delete the files above. On apt, the installer also answers the VS Code package's question about adding Microsoft's repository with "no".
