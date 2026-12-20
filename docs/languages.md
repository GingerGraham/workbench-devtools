# Languages

This page covers what the module puts on `PATH` for Go, Python, Node, Rust, asdf and mise, when it does so, and how to change it. Read it when a tool installed in your home folder is "command not found", or when a tool is found that you did not expect.

## The problem

Language tools install into your home folder: `go install` into `~/go/bin`, `cargo install` into `~/.cargo/bin`, `npm install -g` into a folder under `~/.nvm`. A new shell does not look there until something adds the folder to `PATH`. The usual fix is a few lines in `~/.bashrc` that you copy from each tool's install page and then forget.

Two things make that harder than it looks:

- **Speed.** nvm takes noticeable time to load. Loading it in every shell slows every terminal you open.
- **Safety.** A folder you can write to, placed at the front of `PATH`, lets any program dropped into it replace a system command such as `ls` or `sudo`.

This module adds the folders for you, at the end of `PATH`, and delays the slow part.

## How it works

The module runs early in shell start, before the tool-specific files. It only reacts to what exists. A folder that is missing is skipped, and nothing is created.

| Tool | The module looks for | What it does | Where on `PATH` |
|---|---|---|---|
| Go | `/usr/local/go/bin` | Adds it. | The front |
| Go | `~/go` | Sets `GOPATH` to `~/go` and adds `~/go/bin`. | The end |
| pyenv | `~/.pyenv` | Sets `PYENV_ROOT` and adds `~/.pyenv/bin`. | The end |
| Cargo | `~/.cargo/bin` | Adds it. | The end |
| nvm | `~/.nvm/nvm.sh` | Sets up lazy loading, and adds the default Node's `bin`. See [Node and nvm](#node-and-nvm). | The front |
| asdf | `~/.asdf/asdf.sh` | Loads it. Whatever asdf puts on `PATH` is asdf's own doing. | asdf decides |

`~/.local/bin` is added by workbench-core, not by this module.

### Why the end, and the exceptions

Your own folders (`~/go/bin`, `~/.pyenv/bin`, `~/.cargo/bin`) go at the end so a program dropped there cannot shadow a system command. If one is already on `PATH`, it stays where your own startup files put it, and it is never added twice.

Two folders go at the front on purpose:

- `/usr/local/go/bin` is owned by root and was put there deliberately, so a newer Go than your distro's wins.
- Your default Node's `bin` folder. This is the one folder you own that goes first. nvm puts it there itself when it loads, and a global tool's `#!/usr/bin/env node` line must find that Node rather than an older one from your distro.

A consequence of the order: if you have both a distro Rust and rustup, the distro's `cargo` wins over `~/.cargo/bin/cargo`. To prefer rustup's, put it first in `settings.sh`:

```sh
PATH="$HOME/.cargo/bin:$PATH"
```

`wb settings edit` opens that file. See [Settings](reference.md#settings) for where each setting goes.

### Go

`GOPATH` and `~/go/bin` are set only when `~/go` exists. Go creates it the first time you run `go install` or download a module, so a fresh Go install has no `~/go/bin` on `PATH` until then.

When `go` is on `PATH`, the module also sets `GO_VERSION` for the shell, with the leading `go` and any build suffix removed (`go1.26.5-X:nodwarf5` becomes `1.26.5`). `get-go-version` reads it again and prints it:

```sh
get-go-version
```

```text
[INFO] Go version: 1.26.5
```

`get-go-version` exists only while `go` is installed. `wb functions` lists it under "available once tooling is installed" otherwise.

## Node and nvm

nvm is the Node Version Manager. It installs several Node versions side by side and switches between them. Its script takes noticeable time to load, so the module does not load it at shell start.

### Lazy loading

`nvm`, `node`, `npm` and `npx` become stand-ins. The first time you run any of them, the stand-ins are removed, nvm loads (with its bash completion), and your command runs as if nothing happened. The first call is slower. Every later call is not.

The stand-ins are skipped when nvm is already active in the shell, for example because your own `~/.bashrc` loads it. The module treats nvm as active when an `nvm` function exists or `NVM_BIN` is set. This keeps its stand-ins from replacing your real `nvm` and hiding your real `node`.

The module looks for nvm in `NVM_DIR`, and in `~/.nvm` when that is not set. It does not look in `${XDG_CONFIG_HOME}/nvm`. If your nvm lives there, export `NVM_DIR` in your own startup file or in `settings.sh`. The installer does look there. See [Reference](reference.md#installers).

### The default Node on `PATH`

Tools you install with `npm install -g` live in the `bin` folder of the Node that was active when you installed them. Until nvm loads, nothing puts that folder on `PATH`, so a global tool such as `bw` (the Bitwarden command-line tool) would be "command not found" in a new terminal.

To avoid that, the module reads nvm's `default` alias without loading nvm, and adds that Node's `bin` folder at shell start. It follows alias files the way nvm does, up to five steps: `default` to `lts/*`, to `lts/jod`, to `v22.20.0`. It then picks the version like this:

| `default` points at | Folder added |
|---|---|
| A full version, `22.20.0` | That version, if installed |
| A partial version, `22` or `22.11` | The highest installed version that matches |
| `node` or `stable` | The highest installed version |
| `system`, or a name it cannot follow | Nothing |
| A version that is not installed | Nothing |

When nvm loads, `nvm use` replaces this entry in place. A reload of your shell config does not add it a second time. Because the folder is on `PATH` from the start, `wb tools list --status` also finds global tools such as `bw` there.

Check what you have, and change it:

```sh
nvm alias default        # shows the current default (loads nvm on first use)
nvm alias default 22     # new shells now start with the highest installed 22
```

Any other Node tool that you install globally, such as `copilot`, works the same way.

### Installing nvm

```sh
wb tools install nvm
```

This installs nvm and, if you have no nvm-managed Node, the current LTS release as your default. See [Reference](reference.md#nvm) for everything it does, including two points you should read first: nvm's own script is not checked, and it adds lines to your shell profile.

## Python

Without any setting, the module does one thing for Python: it adds `~/.pyenv/bin` to `PATH` when `~/.pyenv` exists. `uv` installs into `~/.local/bin`, which workbench-core already keeps on `PATH`.

Choosing between uv and pyenv shims is a separate step that you opt in to. pyenv shims are small wrapper programs that pick the right Python version for a folder. If they come before uv's Pythons, they decide which `python` runs.

The module provides a function for that choice, `_dotfiles_init_python_manager`, and does not call it for you. Nothing else calls it either, so `WORKBENCH_PYTHON_MANAGER` has no effect until you add the call. To opt in, put this in `settings.sh` (`wb settings edit`):

```sh
WORKBENCH_PYTHON_MANAGER=pyenv
command -v _dotfiles_init_python_manager &>/dev/null && _dotfiles_init_python_manager
```

The `command -v` guard is required. workbench reads `settings.sh` twice: once before the module files load, when the function does not exist yet, and again after, when it does. Without the guard, the first read prints an error on every shell start.

`WORKBENCH_PYTHON_MANAGER` takes four values:

| Value | pyenv shims | Notes |
|---|---|---|
| `auto` (the default) | Only if uv is not installed | Also what any other value means |
| `uv` | Never | |
| `pyenv` | Always | |
| `both` | Always | Same as `pyenv` |

Whatever the value, the function does these things:

- When `uv` is installed, it exports `UV_TOOL_BIN_DIR=~/.local/bin`, so `uv tool install` puts programs where `PATH` already looks.
- It stops without doing anything else unless `~/.pyenv` exists and `pyenv` is on `PATH`.
- When pyenv shims are wanted, it runs `pyenv init`, and `pyenv virtualenv-init` when the virtualenv plugin is present.

To see which it chose, start a shell with `WORKBENCH_DEBUG=true` and look for the line starting `python manager:`. [Getting started](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/getting-started.md) in the core guide lists this setting.

### uv completions

When `uv` is installed, the module gives you tab completion for it. The completion script takes a moment to generate, so it is cached per shell and per uv version in `~/.cache/workbench/completions/` (or under `XDG_CACHE_HOME`). When uv upgrades, the new script is generated and the old one is deleted. If generating fails, nothing is cached and the next shell tries again. Deleting the files is always safe.

## mise

mise is one tool that installs and switches versions of many languages and tools: Node, Python, Go, Terraform and more. Each project lists what it wants in a `mise.toml`, and mise provides it when you are in that folder. Pick it over nvm, uv, pyenv or tenv when you want one tool for several languages and a per-project file that says which versions.

```sh
wb tools install mise
mise use -g node@lts      # Node, for every folder
mise use python@3.13      # Python, for this project: writes mise.toml
```

See [Reference](reference.md#mise) for how it installs and what is checked.

### Activation

New shells activate mise, when it is installed. `WORKBENCH_MISE_ACTIVATE` in `settings.sh` chooses how:

| Value | What it does | Use it when |
|---|---|---|
| `shims` (the default) | Puts mise's shim folder on `PATH`. mise resolves the project's versions when you run a tool. No prompt hook. | Almost always. It works alongside direnv. |
| `full` | Runs `mise activate`, which adds a prompt hook. mise also loads `[env]` from `mise.toml` into the shell. | You do not use direnv. |
| `off` | Does not activate mise. | You activate it yourself. |

`shims` is the default because workbench-git gives every project a direnv `.envrc`. mise says that running its prompt hook together with direnv's is not supported: both change `PATH` when you change folder, and can disagree. `full` is offered for hosts without direnv.

What you get in an interactive shell:

| | `shims` | `full` | `off` |
|---|---|---|---|
| A project's tools on `PATH` | Yes, resolved when you run them | Yes, updated when you change folder | No |
| `[env]` from `mise.toml` set in the shell | No | Yes | No |
| `mise shell` and `mise deactivate` | No. mise answers "not activated" | Yes | No |
| Prompt hook | No | Yes | No |

Completions for `mise` itself load in bash and zsh whatever the value, including `off`. They need no `bash-completion` package.

An activation that is already in the shell, from your own startup file for example, is not repeated. If you activate mise yourself, set `off` so there is one activation and you know which.

`mise activate --shims` moves mise's shim folder to the front of `PATH` each time it runs. That is mise's own behaviour for a tool you chose to install. It is not workbench reordering `PATH`.

To check what a shell did, run `mise doctor` and look at these two lines:

| Setting | `activated` | `shims_on_path` |
|---|---|---|
| `shims` | `no` | `yes` |
| `full` | `yes` | `yes` |
| `off` | `no` | `no` |

`activated: no` under `shims` is correct: mise's word "activated" means the prompt hook. To see which mode workbench chose, start a shell with `WORKBENCH_DEBUG=true` and look for the line starting `mise:`. It reads `mise: activated (shims, shell=bash)`, or says why it did nothing.

Only bash and zsh are set up. fish, Nushell, Xonsh, Elvish and PowerShell are not supported by workbench, so the module never runs `mise activate` for them. Use mise's own [shell setup](https://mise.jdx.dev/shell-setup.html) there, with `WORKBENCH_MISE_ACTIVATE=off` if you also load workbench.

### Non-interactive shells and programs

The setting above applies to shells you type into. Other things that run commands do not read the same files:

| What runs | Does it get mise? |
|---|---|
| An interactive bash or zsh | Yes, as set above. |
| A non-interactive zsh: `zsh -c`, a zsh script, an ssh command | Yes, always as `shims`, even with `full`. There is no prompt for a hook to run on. workbench loads in these shells through `~/.zshenv`. |
| A bash script, or a command run by cron | No. bash reads no startup file for these, so workbench is not loaded and nothing puts the shims on `PATH`. |
| A bash command run over ssh | It depends. bash reads `~/.bashrc` for these, and workbench's line is at the end of it. Some distributions' `~/.bashrc` return early when the shell is not interactive, before that line. Where it does load, mise gets `shims`. |
| A program started from your desktop launcher or a service | No. It never reads shell startup files, so an editor started this way does not see mise's tools. |
| An editor started from a terminal, for example `code .` | Yes. It inherits the terminal's `PATH`. |

For the cases that get nothing, pick one:

- **Call mise explicitly.** `mise exec -- node script.js` runs one command with the project's tools and `[env]`. `mise run <task>` runs a task from `mise.toml`. Neither needs activation. This is what mise recommends for scripts and CI.
- **Put the shim folder on `PATH` for the whole script.** Near the top of a bash script:

  ```sh
  eval "$(mise activate bash --shims)"
  ```

  Use the full path, `~/.local/bin/mise`, if `mise` is not on the script's `PATH`.
- **Put the shim folder on `PATH` for the whole session.** Add it to a file your login session reads, such as `~/.profile`:

  ```sh
  export PATH="$HOME/.local/share/mise/shims:$PATH"
  ```

  A program started from the desktop launcher then finds it only after you log out and in again. This is how to make an editor started outside a terminal see mise's tools.

Shims never set `[env]` variables. Only `mise exec`, `mise run` and `full` activation do.

The shim folder is `~/.local/share/mise/shims` unless `MISE_DATA_DIR` or `MISE_SHIMS_DIR` moves it. `mise doctor` prints the real path on its `shims:` line. The folder does not exist until mise has installed a tool or you run `mise reshim`.

### One manager per language

Use one manager for each language. With nvm installed, the module's `node`, `npm` and `npx` stand-ins run before anything on `PATH`, so they win over mise's Node shims in an interactive shell. The same applies to pyenv's shims against mise's Python, and tenv against mise's Terraform. Either do not install nvm, or do not use mise for Node.

### Staying on one version

```sh
mise-pin                 # pick a recent release from a list
mise-pin 2026.12.0       # pin that release and install it
mise-pin --current       # pin the version that is installed, downloading nothing
mise-unpin               # follow releases again
```

While mise is pinned, `wb tools upgrade mise` installs the pinned release, and `mise self-update` and mise's automatic updates refuse. See [Reference](reference.md#mise-pin-and-mise-unpin) for what a pin needs and what can still get past it.

A pin holds the mise program itself. To require at least some mise version for one project, set `min_version` in that project's `mise.toml`: mise's own setting for "at least this version".

### Updating

`mise self-update` works on a mise that came from the release download, and verifies signatures itself. A mise from Homebrew or pacman updates through that package manager.

## Rust and asdf

`~/.cargo/bin` is added at the end of `PATH` when it exists. That is all the module does for Rust. The tools themselves come from rustup or your distro.

asdf is loaded by sourcing `~/.asdf/asdf.sh`. If your asdf has no such file, the module does nothing for it, and you add asdf's shims folder to `PATH` yourself in `settings.sh`.

## Terraform version managers

Terraform tooling is not wired up here. `wb tools install terraform` and `wb tools install tenv` come from [workbench-iac](https://github.com/GingerGraham/workbench-iac).

The module does not turn tenv's auto-install on. To have tenv install missing versions when a project asks for them, set it yourself in `settings.sh`:

```sh
export TENV_AUTO_INSTALL=true
```

To keep using tfenv, put it on `PATH` yourself:

```sh
[ -d "$HOME/.tfenv/bin" ] && PATH="$HOME/.tfenv/bin:$PATH"
```

## Files and undoing it

The module reads these and creates nothing, except the uv completion cache above.

- To stop a folder being added, remove or rename it. For example, no `~/.cargo` means no Cargo entry.
- To stop the nvm stand-ins, load nvm yourself in your startup file. The module then leaves it alone.
- To stop the module altogether, run `wb remove devtools`. Your `settings.sh` is not touched.

## Related

- [Reference](reference.md): every setting, file and installer.
- [Workspaces](workspaces.md): open VS Code workspaces by name.
- [Password managers](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/password-managers.md) in workbench-gpg: `bw` installed through npm relies on the Node folder above.
- [workbench-ai](https://github.com/GingerGraham/workbench-ai): its tools install through npm and uv.
- [Existing setups](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/existing-setups.md) in the core guide: how workbench coexists with PATH lines you already have.
