# Upgrading

This page lists what changed for people who used an earlier version, and what to do about each change. Every item says what you see and what to do. [CHANGELOG.md](../CHANGELOG.md) has the full history.

## If you used `open-workspace` from workbench-shell

`open-workspace` moved here from workbench-shell in 1.1.0. The old one searched one folder, `~/Development/workspaces`. This one searches `workspaces/` folders under your projects folder, by Context and Provider. See [Workspaces](workspaces.md).

To keep your old folder, list it in `settings.sh`:

```sh
WORKBENCH_WORKSPACES_EXTRA_DIRS="~/Development/workspaces"
```

Workspaces in that folder have no Context or Provider, so you open them by name: `open-workspace <name>`.

## If `open-workspace` opens the wrong VS Code

Before 1.2.0, having `code-insiders` installed made it the default. Now `code` is used, and `code-insiders` only when `code` is not installed. To keep using Insiders:

```sh
WORKBENCH_WORKSPACE_EDITOR=code-insiders
```

## If you used `install-edit-version`

It was removed in 1.0.0, because installers take no arguments. Pin a release with a variable instead:

```sh
EDIT_VERSION=v2.0.0 wb tools install edit
```

`list-edit-releases` shows which tags exist.

## If you used tfenv or tenv

Since 1.0.0 the module no longer sets `TFENV_ROOT` or puts `~/.tfenv/bin` on `PATH`, and it no longer turns on tenv's auto-install.

- `wb tools install terraform` and `wb tools install tenv` come from [workbench-iac](https://github.com/GingerGraham/workbench-iac).
- To keep tfenv, put it on `PATH` in `settings.sh`. See [Languages](languages.md#terraform-version-managers).
- To have tenv install missing versions, set `TENV_AUTO_INSTALL=true` in `settings.sh`.

## If a tool is found in a different order

Since 1.0.2, `~/go/bin`, `~/.pyenv/bin` and `~/.cargo/bin` go at the end of `PATH`, not the front. A program dropped into one of them can no longer replace a system command such as `ls` or `sudo`. A folder that was already on `PATH` stays where your own startup files put it, and none is added twice. `/usr/local/go/bin` still goes first.

If you have both a distro Rust and rustup, the distro's `cargo` now wins. To prefer rustup's, put `~/.cargo/bin` first in `settings.sh`:

```sh
PATH="$HOME/.cargo/bin:$PATH"
```

## If `bw` or another global npm tool was "command not found"

Fixed in 1.2.1. Tools installed with `npm install -g` now work in a new shell before nvm has loaded, because the default Node's `bin` folder is on `PATH` from the start. There is nothing to change. See [Languages](languages.md#the-default-node-on-path).

## If you have both nvm and the module's lazy loading

If your own startup file already loads nvm, the module leaves nvm alone (since 1.0.1). It no longer replaces a loaded `nvm` with a stand-in that hides your real `node`.

## If the Python manager snippet printed an error

Since 1.0.0, the snippet in [Languages](languages.md#python) needs the `command -v` guard. Without it, the first read of `settings.sh` runs before the function exists and prints an error on every shell start.
