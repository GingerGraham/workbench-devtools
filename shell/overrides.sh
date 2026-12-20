#!/usr/bin/env bash
# shell/overrides.sh — workbench-devtools
# Uncomment any of these to change workbench-devtools' defaults. This file
# is yours: workbench deploys it once, to
# ~/.config/workbench/local/overrides/devtools.sh, and never changes it
# again. A value in settings.sh wins over one set here.

# Pin mise to one release. `mise-pin <version>` writes this line for you,
# and `mise-unpin` removes it.
# export WORKBENCH_MISE_VERSION="v2026.12.0"

# How new shells activate mise: shims (default), full or off.
# full is not supported by mise alongside direnv.
# export WORKBENCH_MISE_ACTIVATE="shims"

# Install mise from its signed release even where Homebrew or pacman
# could: auto (default) or release.
# export WORKBENCH_MISE_ROUTE="release"

# Hours a new mise release must be public before an unpinned install
# takes it. 0 takes the newest.
# export WORKBENCH_MISE_MIN_RELEASE_AGE_HOURS="24"

# Python manager election, read by _dotfiles_init_python_manager:
# auto, uv, pyenv or both.
# export WORKBENCH_PYTHON_MANAGER="auto"

# Extra folders for open-workspace to search, separated by colons.
# export WORKBENCH_WORKSPACES_EXTRA_DIRS=""
