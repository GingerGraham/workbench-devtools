# workbench-devtools

Makes your language tools work in every new shell, opens your VS Code workspaces by name, and installs a few developer tools. It covers Go, Python, Node and Rust, plus nvm, uv, mise, jq, Microsoft Edit, snapd, VS Code and Zed.

## Why use it

- A tool you installed into your home folder (`go install`, `cargo install`, `npm install -g`) works in a new shell without you editing `~/.bashrc`.
- Your shell starts quickly. nvm loads the first time you use `nvm`, `node`, `npm` or `npx`, yet tools installed with `npm install -g`, such as `bw`, already work before that.
- Folders you own go at the end of `PATH`, so a program dropped into one of them cannot replace `ls` or `sudo`.
- `open-workspace` finds a VS Code workspace by Context and Provider instead of by a path you have to remember.
- `wb tools install nvm`, `uv`, `mise`, `jq`, `edit`, `snapd`, `vscode`, `vscode-insiders` and `zed` do the right thing on Fedora, Debian, openSUSE, Arch and macOS, and say what they could not check.

## Install

Needs [workbench-core](https://github.com/GingerGraham/workbench-core) only. Only the `full` bundle includes it, so most people add it with `wb add`.

```sh
wb add devtools
```

New to workbench? Start with [Getting started](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/getting-started.md).

## Quick start

```sh
wb tools install nvm         # Node, through nvm, with the current LTS as the default
wb tools install uv          # Python tooling
wb tools install mise        # one version manager for many languages
get-go-version               # the Go version on your PATH, if you have Go
open-workspace               # list your *.code-workspace files and pick one
open-workspace acme github platform   # open one by Context, Provider and name
wb functions                 # everything this module defines
```

## What it does

### Language environments

When a shell starts, the module looks for Go, pyenv and Cargo in their usual home-folder places and puts their `bin` folders on `PATH`. It also loads asdf if you have it. Nothing is created and nothing is installed. See [Languages](docs/languages.md).

### Node and nvm

nvm is slow to load, so the module replaces `nvm`, `node`, `npm` and `npx` with stand-ins that load it on first use. It also puts your default Node's `bin` folder on `PATH` straight away, so global npm tools run before nvm has loaded. See [Languages](docs/languages.md#node-and-nvm).

### Python managers

Without any setting, the module only adds `~/.pyenv/bin` to `PATH`. Choosing between uv and pyenv shims is something you opt in to, from `settings.sh`. See [Languages](docs/languages.md#python).

### mise

mise is installed from its signed release, never through its install script, and is activated in new shells in a mode that works with direnv. `mise-pin` keeps it on one release. See [Languages](docs/languages.md#mise), including [scripts, cron and editors](docs/languages.md#non-interactive-shells-and-programs).

### Workspaces

`open-workspace` looks for `*.code-workspace` files in `workspaces/` folders under your projects folder, and opens the one you pick or name. See [Workspaces](docs/workspaces.md).

### Installers

Nine installers: `nvm`, `edit`, `jq`, `uv`, `mise`, `snapd`, and the code editors `vscode`, `vscode-insiders` and `zed`. Run `wb tools install <name>`, and the same command again to upgrade. Downloads are checked against a published SHA-256 where one exists, mise's release is checked against its signed checksums, and nvm's own install script is not checked. See [Reference](docs/reference.md#installers).

## Guides

| Page | Read it when | In the shell |
|---|---|---|
| [Languages](docs/languages.md) | A tool is not found, or you want to know what is on `PATH` and why. | `wb module docs devtools languages` |
| [Code editors](docs/editors.md) | You want VS Code or Zed. | `wb module docs devtools editors` |
| [Workspaces](docs/workspaces.md) | You open VS Code workspaces and want to do it by name. | `wb module docs devtools workspaces` |
| [Reference](docs/reference.md) | You want every function, installer, setting and file. | `wb module docs devtools reference` |
| [Upgrading](docs/upgrading.md) | You used an older version, or tfenv. | `wb module docs devtools upgrading` |

## Works with

- [workbench-git](https://github.com/GingerGraham/workbench-git): `open-workspace` searches the same `<Context>/<Provider>` folders as your projects. See [Projects](https://github.com/GingerGraham/workbench-git/blob/main/docs/projects.md).
- [workbench-gpg](https://github.com/GingerGraham/workbench-gpg): the Bitwarden CLI (`bw`) installed through npm needs the Node that nvm provides. See [Password managers](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/password-managers.md).
- [workbench-ai](https://github.com/GingerGraham/workbench-ai): its tools install through npm and uv, so they need `wb tools install nvm` and `uv` from this module.
- [workbench-iac](https://github.com/GingerGraham/workbench-iac): `wb tools install terraform` and `tenv` live there. This module no longer manages tfenv. See [Upgrading](docs/upgrading.md).
- [workbench-desktop](https://github.com/GingerGraham/workbench-desktop): the `flatpak` installer lives there, with the apps that use it.
- [workbench-shell](https://github.com/GingerGraham/workbench-shell): `open-workspace` used to live there. See its [upgrading page](https://github.com/GingerGraham/workbench-shell/blob/main/docs/upgrading.md).
- [workbench-distro](https://github.com/GingerGraham/workbench-distro): on macOS, `wb tools install jq` needs Homebrew, and that module installs it.

## Requirements

Needs workbench-core only. Bash or zsh, on Linux or macOS.

- Every language tool is optional. A folder that does not exist is skipped.
- The installers need `curl`. `edit`, `uv`, `mise` and Zed on Linux also need `tar`, and `mise` needs `gpg` (the `gnupg` package) on its release route. Installing a distro package needs `sudo`, or `run0` where `sudo` is not available to you.
- On macOS, `jq` and the code editors install through Homebrew.
- `open-workspace` needs VS Code (`code` or `code-insiders`), or the editor you name in `WORKBENCH_WORKSPACE_EDITOR`.

## Working on this module

See [CONTRIBUTING.md](CONTRIBUTING.md), [CHANGELOG.md](CHANGELOG.md) and [SECURITY.md](SECURITY.md). Design notes are in [docs/dev/notes.md](docs/dev/notes.md).
