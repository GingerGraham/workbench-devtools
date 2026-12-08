# workbench-devtools

General dev-environment tooling — Go, Python (uv/pyenv), Node (nvm) PATH/env
wiring, plus installers for nvm, Microsoft Edit, jq, uv, and snapd — for the
[`workbench`](https://github.com/GingerGraham/workbench-core) ecosystem.

An **ecosystem module** (`workbench-core` ARCHITECTURE.md §2) — meaningless
standalone. Requires `workbench-core` installed first:

```sh
wb add devtools
```

## What this gives you

- Go/Python/Node/Cargo/asdf PATH and environment wiring, loaded
  at tier `env` (before `tools`/`platform`/`distro`/`lazy`).
- With nvm, the default Node's `bin` directory is on `PATH` from shell
  start, so tools installed with `npm install -g` (such as `bw`) run before
  anything has loaded nvm. nvm itself still loads on first use of `nvm`,
  `node`, `npm` or `npx`.
- `get-go-version` — prints the active Go toolchain version.
- `uv` shell completions (version-stamped cache, refreshed on upgrade).
- `list-edit-releases` — interactive helper.
- `open-workspace` — open a VS Code `*.code-workspace` file by Context,
  Provider and name; see [Workspaces](#workspaces).
- Installers for `nvm`, `edit` (Microsoft Edit), `jq`, `uv` and `snapd` —
  run `wb tools install <name>` (and `wb tools upgrade <name>` later).

The `flatpak` installer lives in `workbench-desktop` instead: Flatpak exists
specifically to distribute GUI applications, so it belongs with its
consumers rather than here.

## Installer options

Installers take no arguments (workbench-core `docs/decisions-log.md` D102).
Options are environment variables:

| Variable | Installer | Effect |
|---|---|---|
| `EDIT_VERSION` | `edit` | Install that release instead of the latest, e.g. `EDIT_VERSION=v2.0.0 wb tools install edit`. `list-edit-releases` shows recent tags. |
| `WORKBENCH_ALLOW_AUR` | `snapd` | On Arch, snapd comes only from the AUR. Set `WORKBENCH_ALLOW_AUR=true` in `~/.config/workbench/local/settings.sh` to let the installer build it (with `yay`, or `makepkg`). Without it, the installer prints the command to run yourself and stops (D100). |

On openSUSE, `wb tools install snapd` needs the `snappy` repository added
first. It doesn't add it for you: there's no pinned key for that repository,
and auto-importing whatever key it serves would make that key trusted for
every package. Add it and accept its key yourself
([snapcraft.io/docs/installing-snap-on-opensuse](https://snapcraft.io/docs/installing-snap-on-opensuse)),
then run the installer again. It prints the exact `zypper` commands.

## Workspaces

`open-workspace` finds VS Code `*.code-workspace` files beside your projects
and opens one in VS Code: `code`, or `code-insiders` when `code` isn't
installed.

It looks in `workspaces/` folders under your projects base (workbench-git's
`projects_base`, or `~/Projects` without it):

```
~/Projects/workspaces/                       shared by every Context
~/Projects/<Context>/workspaces/             one Context
~/Projects/<Context>/<Provider>/workspaces/  one Context and Provider
```

```sh
open-workspace                         # list everything, pick one
open-workspace acme                    # just the Acme Context
open-workspace acme github             # just Acme/GitHub
open-workspace platform                # opens it if the name is unique
open-workspace acme github platform    # opens exactly that one
```

Matching ignores case. A single word is a Context if one has that name,
otherwise a workspace name. When the words you give leave only one
workspace, it opens without asking; with no words, you always get the list.
Each open prints what it opened and in which editor. Tab completion offers
Contexts, Providers and names.

For workspace files kept elsewhere, list their folders (colon-separated) in
`~/.config/workbench/local/settings.sh`. Each is searched recursively:

```sh
WORKBENCH_WORKSPACES_EXTRA_DIRS="~/Development/workspaces"
```

To choose the editor, set `WORKBENCH_WORKSPACE_EDITOR` in the same file. Any
command that opens a `*.code-workspace` file works (`code-insiders`,
`codium`, `cursor`). If the editor you name isn't installed, `open-workspace`
says so instead of using another one.

```sh
WORKBENCH_WORKSPACE_EDITOR=code-insiders
```

To try another editor for one call without changing the default:

```sh
WORKBENCH_WORKSPACE_EDITOR=code-insiders open-workspace workbench
```

## Python manager control

`_dotfiles_init_python_manager` (in `shell/development.sh`) is defined but
**not** auto-invoked. The precursor's `loader.sh` called it explicitly after
sourcing local overrides, so a user's manager preference could still steer
pyenv-shim initialisation; `workbench-core`'s loader has no equivalent
"run this after local overrides" hook for module-registered content. If you
want pyenv shims initialised, opt in from your own
`~/.config/workbench/local/settings.sh`:

```sh
WORKBENCH_PYTHON_MANAGER=pyenv
command -v _dotfiles_init_python_manager &>/dev/null && _dotfiles_init_python_manager
```

The `command -v` guard is needed: the loader sources `settings.sh` once
before the module tiers, when the function isn't defined yet, and again
after them, when it is. Unguarded, the first pass prints an error on every
shell start.

`WORKBENCH_PYTHON_MANAGER` accepts `auto` (default — pyenv shims only if
`uv` is absent), `uv`, `pyenv`, or `both`.

## Requires

Nothing at install time — each tool is installed on demand with
`wb tools install <name>`.

## tfenv and tenv

workbench no longer manages tfenv (D103). `wb tools install terraform`
(workbench-iac) installs terraform directly, and `wb tools install tenv`
installs tenv. To keep using tfenv, put it on `PATH` yourself in
`~/.config/workbench/local/settings.sh`:

```sh
[ -d "$HOME/.tfenv/bin" ] && PATH="$HOME/.tfenv/bin:$PATH"
```

This module no longer turns on tenv's auto-install. To have tenv install
missing versions on demand, set it yourself in
`~/.config/workbench/local/settings.sh`:

```sh
export TENV_AUTO_INSTALL=true
```
