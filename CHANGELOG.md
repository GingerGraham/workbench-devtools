# Changelog

All notable changes to `workbench-devtools` are documented here.

## [Unreleased]

## [1.4.0] - 2026-12-28

### Added

- `wb tools install vscode`, `vscode-insiders` and `zed` install and update the editors on Linux and macOS. An editor you already have is updated the way it was installed, never duplicated.
- VS Code comes from Microsoft's repository with its signing key pinned. Zed on Linux is the GitHub release, checked against its published SHA-256. A new install is refused on WSL.
- On Fedora 45 and similar, the VS Code installers add the OpenSSL 3 library that extension signature checks need.

## [1.3.0] - 2026-12-20

### Added

- `wb tools install mise` installs mise, the tool version manager. It uses Homebrew on macOS and pacman on Arch. Elsewhere it downloads the release from GitHub and checks it against checksums signed with mise's release key. It never runs mise's install script.
- mise is activated in new shells, in shims mode by default so it works alongside direnv. `WORKBENCH_MISE_ACTIVATE` chooses `shims`, `full` or `off`. A non-interactive shell always gets shims. The docs cover what each mode gives, what `mise doctor` reports, and how scripts, cron and editors get mise's tools.
- `mise-pin` keeps mise on one release: pick from a list, name a version, or pin the one installed with `--current`. `wb tools upgrade mise` installs the pinned release, and `mise self-update` refuses until `mise-unpin`.
- workbench-devtools now ships an overrides file, `~/.config/workbench/local/overrides/devtools.sh`, listing the settings you can change.

### Changed

- workbench-devtools now needs workbench-core 2.39.0 or later, for the release picker `mise-pin` shows. `wb update` brings core up to date.

## [1.2.4] - 2026-12-16

### Fixed

- `install-edit` and `install-snapd` no longer occasionally misread a valid `EDIT_VERSION` or an openSUSE Tumbleweed host as the wrong value on a slow machine. A text check that piped into `grep -q` could fail at random under `set -o pipefail`; it now reads the text directly.

## [1.2.3] - 2026-12-10

### Fixed

- Opening a shell no longer makes the distro offer to install `uv` when it isn't installed (Fedora's PackageKit prompt).

## [1.2.2] - 2026-12-08

### Changed

- Updating documentation

## [1.2.1] - 2026-12-08

### Fixed

- **Tools installed with `npm install -g` under nvm work in a new shell.**
  The lazy nvm stubs left the default Node's `bin` directory off `PATH`
  until an `nvm`, `node`, `npm` or `npx` command ran. Until then `bw` and
  other npm-global tools were "command not found", and `wb tools list
  --status` showed them as not installed. The directory is now added at
  shell start without loading nvm (workbench-core D147).

## [1.2.0] - 2026-12-05

### Added

- **`WORKBENCH_WORKSPACE_EDITOR` chooses the editor `open-workspace` uses.**
  Set it in `~/.config/workbench/local/settings.sh` (`code-insiders`,
  `codium`, `cursor`, …) or for one call
  (`WORKBENCH_WORKSPACE_EDITOR=code-insiders open-workspace <name>`). If the
  editor you name isn't installed, `open-workspace` says so instead of using
  another one.

### Changed

- **`open-workspace` uses stable `code` by default**, and `code-insiders`
  only when `code` isn't installed. Before, having Insiders installed made it
  the default. Set `WORKBENCH_WORKSPACE_EDITOR=code-insiders` to keep using
  Insiders.

### Fixed

- **`open-workspace` with no arguments always shows the list.** With only
  one workspace it used to open VS Code without a word. That looked like it
  did nothing when the workspace was already open, because VS Code only
  focuses the existing window. Every open now prints what it is opening,
  from where, and in which editor.

## [1.1.0] - 2026-12-04

### Added

- **`open-workspace` finds VS Code workspaces by Context and Provider.**
  It looks in `workspaces/` folders under your projects base
  (`~/Projects/workspaces/`, `~/Projects/<Context>/workspaces/` and
  `~/Projects/<Context>/<Provider>/workspaces/`), plus any folder in
  `WORKBENCH_WORKSPACES_EXTRA_DIRS`. `open-workspace <context>` narrows the
  list, `open-workspace <name>` opens a workspace directly when the name is
  unique, and `open-workspace <context> <provider> <name>` opens exactly
  that one. Tab completion offers Contexts, Providers and names. Moved here
  from workbench-shell, which searched only `~/Development/workspaces`.

## [1.0.4] - 2026-12-02

### Fixed

- **`wb tools install nvm` now makes sure the Node it installs can start.**
  nvm downloads the official Node.js binary, which links `libatomic.so.1`.
  Minimal images don't ship that library (Fedora's WSL image, `fedora:latest`,
  `debian:stable`, `ubuntu:latest`), so Node failed with `error while loading
  shared libraries: libatomic.so.1` and the install ended with an empty
  `nvm ready — node , npm ` line. The installer now runs Node after setting it
  up. When a shared library is the only problem, it installs the package that
  provides it (`libatomic` on Fedora, `libatomic1` on Debian, Ubuntu and
  SUSE, the same for `libstdc++`) through your usual `sudo`/`run0`, and runs
  Node again. Any other failure stops the install with the loader's own
  message. Re-running `wb tools upgrade nvm` repairs a host that is already
  broken, with no other step.

## [1.0.3] - 2026-11-29

### Changed

- **`wb tools install jq` on a Mac without Homebrew now says how to get it.**
  The stop used to read only "brew is required on macOS". On a host that has
  workbench-distro it now names `wb tools install brew`; anywhere else it
  links https://brew.sh.

## [1.0.2] - 2026-11-20

### Changed

- **Agent and contributor guidance covers the stale-base CHANGELOG trap
  (workbench-core D115).** `AGENTS.md`, `.github/copilot-instructions.md`,
  `CONTRIBUTING.md`, the PR template and the conventional-commits skill
  checklist now say to check, before opening a PR and before any later
  push, that a release which landed on `main` since you branched hasn't
  left your `[Unreleased]` entry inside the released section, and to look
  at the Release run after merging.

### Fixed

- **`~/go/bin`, `~/.pyenv/bin` and `~/.cargo/bin` no longer go in front of
  the system directories on `PATH`.** They are added at the end, so a
  program dropped into one of them can't shadow a system command such as
  `ls` or `sudo`. A directory already on `PATH` stays where your own
  startup files put it, and none is added twice. `/usr/local/go/bin`
  still goes first, because it is root-owned and installed on purpose.
  If you have both a distro Rust and rustup, the distro's `cargo` now
  wins over `~/.cargo/bin/cargo`; put `~/.cargo/bin` first in
  `~/.config/workbench/local/settings.sh` if you want rustup's.
  (workbench-core#172)

## [1.0.1] - 2026-11-12

### Fixed

- **Installers no longer run the host's `cd`, `cp` or `find` aliases.** An
  alias is expanded when a line is read and a function body is read when
  the function is defined, so a bare `cd` in `shell/installers.sh` ran
  whatever the host profile had aliased it to (zoxide's `z`, ...) by the
  time workbench's files were sourced. `install-snapd`'s Arch AUR build now
  uses `builtin cd`, and `install-edit` uses `command cp` and
  `command find`. Two new tests, `tests/check-no-bare-cd.sh` and
  `tests/check-cd-wrapper.sh` (workbench-core's D110 item 1.1), fail on a
  bare `cd` or `ls` in sourced code and on any host alias baked into a
  function the module defines.

- **`shell/development.sh` no longer stubs an `nvm` that is already
  loaded.** When the user's own rc had sourced nvm (a real `nvm` function,
  or a non-empty `NVM_BIN`), the lazy-load stubs replaced that function and
  a stub `node` shadowed the real one until first use. The stubs are now
  defined only when nvm is not already active. The check uses `declare -f`,
  not `declare -F`, so it is also correct when zsh sources the file.
- **`install-nvm` finds nvm in `${XDG_CONFIG_HOME}/nvm`.** `wb` runs as a
  child of the user's shell, so `NVM_DIR` reaches it only if the rc file
  exported it. When it is unset and `${XDG_CONFIG_HOME}/nvm` exists (where
  nvm's own installer puts it), `install-nvm` and `installed-nvm` use that
  directory instead of creating a second copy in `~/.nvm`.

### Changed

- **Bug report template asks for OS family and environment separately.**
  The single "Platform" dropdown is replaced by an "Operating system"
  dropdown (Fedora/RHEL, Debian/Ubuntu, Arch, SUSE, other Linux, macOS),
  an optional distribution and version field, and an "Environment"
  dropdown (directly on the OS, container, or WSL2), so a report says
  which distro it ran on and whether that was WSL2 or a container.

## [1.0.0] - 2026-10-27

### Added

- **`EDIT_VERSION`** pins the release `wb tools install edit` installs
  (e.g. `EDIT_VERSION=v2.0.0`). A value that doesn't look like a version is
  refused before any request. Documented in the README.

### Changed

- **tenv auto-install is no longer forced on.** `shell/development.sh`
  exported `TENV_AUTO_INSTALL=true` whenever tenv was installed, which
  contradicted workbench-iac's message that auto-install is opt-in. If you
  want tenv auto-install, set `export TENV_AUTO_INSTALL=true` in
  `~/.config/workbench/local/settings.sh`.
- **Requires `workbench-core` Core API `>=1.8`.** `get-devtools-functions`
  is now generated by core from the manifest's `register.getters[]`
  (core's D89), and the installers use core's `_wb_gh_release_asset_url`
  (core's D90) instead of a private copy. The getter's header now reads
  `[INFO] Devtools — functions:`, and it no longer lists itself; the other
  names are unchanged.
- **nvm/node/npm/npx say what they need.** Their availability declaration
  now carries `nvm (~/.nvm/nvm.sh)` and the `wb tools install nvm` hint,
  instead of being listed under "module gave no reason".
- **`list-edit-releases` fails loudly** (`curl -fsS`) when the GitHub API
  request fails, instead of printing nothing.

### Fixed

- **zsh with `uv` installed no longer prints `command not found: compdef`
  at start.** The cached uv completion is sourced only after zsh's
  completion system is initialised, with the same guard workbench-core
  uses for `wb`'s own completions.

- **`get-devtools-functions` lists this module's functions in zsh.** The
  hand-written getter used `${BASH_SOURCE[0]}`, which zsh doesn't set, so
  in zsh it printed a header and `(none)`.
- **README:** `wb tools update` (removed from core) is now
  `wb tools install <name>`, and the `_dotfiles_init_python_manager`
  snippet for `settings.sh` is guarded with `command -v`. Unguarded, it
  errored on every shell start, because `settings.sh` is first sourced
  before module tiers load.

### Removed

- **BREAKING: `install-edit-version` is gone.** Installers take no
  positional arguments (workbench-core D102). Pin a Microsoft Edit release
  with `EDIT_VERSION=v2.0.0 wb tools install edit` instead.
- **BREAKING: tfenv is no longer managed by workbench.** `shell/development.sh`
  no longer sets `TFENV_ROOT` or puts `~/.tfenv/bin` on `PATH` (workbench-core
  D103). `wb tools install terraform` (workbench-iac) installs terraform
  directly, and `wb tools install tenv` installs tenv. To keep using tfenv,
  put `~/.tfenv/bin` on `PATH` in `~/.config/workbench/local/settings.sh`.

### Security

- **`wb tools install snapd` on openSUSE no longer adds the snappy
  repository or auto-imports its key.** There is no pinned key for that
  repository, and `--gpg-auto-import-keys` made whatever key it served a
  root trust anchor (security status N8). Without the repository, the
  installer prints the `zypper addrepo`/`zypper refresh` commands to run
  yourself (accepting the key interactively) and returns 1; with it, it
  installs snapd as before.
- **`wb tools install snapd` on Arch uses the AUR only with
  `WORKBENCH_ALLOW_AUR=true`** in `~/.config/workbench/local/settings.sh`
  (workbench-core D100). Without it, the installer prints `yay -S snapd`
  (or the `makepkg` steps) and returns 1.

## [0.3.2] - 2026-10-26

### Fixed

- **Shell start no longer prints `_wb_alias_availability: command not
  found`.** The nvm/node/npm/npx availability declaration ran in the env
  tier, before core's Core API functions are loaded; it now runs from
  `shell/devtools.sh` (tools tier). As a result those four names are now
  correctly listed as needing nvm on hosts without it, instead of as
  available. Required by workbench-core's module CI clean-shell check (its
  `docs/decisions-log.md` D94).

### Security

- **Annotated the snapd/snappy zypper key refresh as a reviewed
  exception** for `workbench-core`'s CI pattern scanner, which gained a
  check for `--gpg-auto-import-keys` in its WP9 (security review M4).
  The call was already correctly scoped to the `snappy` repo alone, not
  a bare `refresh` that would auto-import keys for every configured
  repo — no behaviour change, just the annotation and a comment
  explaining why it's safe.

## [0.3.1] - 2026-09-25

### Changed

- **`install-uv` no longer pipes astral.sh's installer script into `sh`.**
  It now prefers Fedora's own `uv` package (`dnf`), then a Homebrew
  formula on macOS, then a GitHub release tarball verified against its
  published `.sha256` via workbench-core's `_wb_fetch_verified` — never an
  unverified download run as code. Requires `workbench-core` Core API
  `>=1.4` (security review M3).
- **`jq`'s and Microsoft Edit's GitHub-release binary fallbacks are now
  verified against the release's published SHA-256** (via
  workbench-core's `_wb_gh_asset_digest`/`_wb_fetch_verified`) before
  being installed, instead of downloaded and trusted outright. Edit's
  fallback refuses to install when no digest is published. `jq`'s falls
  back to its upstream `sha256sum.txt` when the GitHub API digest is
  absent. GitHub API calls across `install-edit`,
  `install-edit-version`, `_jq-install-binary`, and `_nvm_latest_version`
  now fail loudly (`curl -fsS`) instead of silently continuing on error.
  Requires `workbench-core` Core API `>=1.4` (security review M3).

## [0.3.0] - 2026-09-23

### Added

- **Manual `workflow_dispatch` release override.** `release.yml` now
  accepts a `bump_type` (patch/minor/major) input to force a release
  through `workbench-core`'s reusable `module-release.yml`, regardless of
  what Conventional Commits since the last tag would compute — a floor,
  never a downgrade of a higher severity already pending. Manual dispatch
  only runs from `main`. See `workbench-core`'s `docs/decisions-log.md` D67.

## [0.2.2] - 2026-09-16

### Fixed

- **`get-devtools-functions` no longer lists `get-go-version`, `nvm`,
  `node`, `npm`, or `npx` on hosts where they can't actually be
  called** — all five are defined only behind a runtime guard (`go`
  present, or `nvm.sh` present) that the getter's static listing
  can't see. Each now carries an availability predicate
  (`_wb_declare_availability`/`_wb_alias_availability`, from
  `workbench-core`'s function-availability-gating convention) so the
  listing matches what's actually usable. Set
  `WORKBENCH_FUNCTIONS_SHOW_ALL=true` to see hidden entries anyway.

## [0.2.1] - 2026-09-15

### Added

- **Agent-instruction files** (`AGENTS.md`, `CLAUDE.md`,
  `.github/copilot-instructions.md`,
  `.claude/skills/conventional-commits/SKILL.md`) — ports
  `workbench-core`'s D32 agent-instruction topology to this repo. See
  `workbench-core`'s `docs/decisions-log.md` D58.
- **Repo governance files** (`.github/PULL_REQUEST_TEMPLATE.md`,
  `.github/ISSUE_TEMPLATE/{bug_report,feature_request,config}.yml`,
  `.github/CODEOWNERS`, `CONTRIBUTING.md`, `SECURITY.md`) — ports
  `workbench-core`'s D31 governance-file topology to this repo,
  piloted on `workbench-git` first. See `workbench-core`'s
  `docs/decisions-log.md` D60.

### Fixed

- **`install-nvm` no longer pipes the nvm install script straight into
  `bash`** — it now downloads to a temp file via `_download_file_robust`,
  verifies the download landed and is non-empty, then executes the file.
  Closes a `scan-patterns` CI finding (remote-script-execution pattern).

## [0.2.0] - 2026-09-09

### Added

- Added `installed-nvm`, `installed-edit`, `installed-jq`, `installed-uv`,
  `installed-snapd` — reports install status to `wb tools upgrade`/
  `wb tools list --status` (workbench-core §12 D43). `install-edit-version`
  deliberately has no predicate — see shell/installers.sh comment for why.

## [0.1.0] - 2026-09-09

### Added

- Initial decomposition from `workbench-precursor` (Wave C):
  Go/Python/Node/tfenv/Cargo/asdf/tenv environment wiring (`shell/go.sh`,
  `shell/development.sh`), `uv` completions, `list-edit-releases`
  (interactive), `install-nvm`/`install-edit`/`install-edit-version`/
  `install-jq`/`install-uv`/`install-snapd` (`wb tools`).

### Changed

- Split `list-edit-releases` out of `installers.sh` into a new
  `shell/devtools.sh` (`register.shell`, tier: tools) — `wb tools` only
  sources `register.installers[].src` files transiently, to invoke one
  `install-<name>` function at a time, so a read-only helper living only in
  `installers.sh` would never actually be reachable from an interactive
  shell.
- `_dotfiles_init_python_manager` is no longer auto-invoked by the loader
  (no equivalent post-local-overrides hook exists in `workbench-core`) —
  it is defined but left as an opt-in call from the user's own
  `~/.config/workbench/local/settings.sh`. `DOTFILES_PYTHON_MANAGER` is
  renamed `WORKBENCH_PYTHON_MANAGER` to match.
- Dropped `_restore_managed_shell_files` from `install-nvm` — moot under
  `workbench-core`'s model, where rc files are plain stubs written once by
  `wb install`/`wb apply`, not git-tracked symlinks that an installer's
  unmanaged PATH edits could dirty.
- `WORKBENCH_OS`/`WORKBENCH_DISTRO`/`WORKBENCH_ARCH`/`WORKBENCH_SHELL`
  replace `DOTFILES_OS`/`DOTFILES_DISTRO`/`DOTFILES_SHELL`.
- `install-flatpak` moved to `workbench-desktop` (its actual consumer
  domain) rather than living here with the rest of the precursor's
  `installers-system.sh` slice.

### Fixed

- `install-edit`'s binary lookup used GNU-only `find -executable`, which
  BSD `find` (macOS — a target platform per `_edit_arch_stem`'s
  `apple-darwin` branch) doesn't support. Switched to the portable
  `-perm -u+x`, matching `workbench-git`'s `gh`/`glab` binary lookups.
- `get-devtools-functions` no longer scans `shell/installers.sh` — its
  `install-*` functions are never sourced into the interactive shell (only
  `wb tools` sources that file, transiently, one function at a time), so
  advertising them there was misleading. Matches the convention already
  used by `workbench-shell`/`workbench-git`/`workbench-gpg`/`workbench-ssh`.
