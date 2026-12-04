#!/usr/bin/env bash
# tests/check-open-workspace.sh — workbench-core docs/decisions-log.md D142.
#
# Behaviour of open-workspace (shell/workspaces.sh): where it looks, how
# its arguments narrow the list, when it opens without asking, and its tab
# completion. Every case runs in bash and, when zsh is installed, in zsh,
# because the loader sources this file in both.
#
# The file expects Core API functions; small stand-ins are defined first.
# VS Code is a stub on PATH that records the file it was asked to open.
#
# Snippets run in the fixture shell, so their $ is meant literally here
# (SC2016); "~/..." is what a user writes in settings.sh, which
# open-workspace expands itself (SC2088).
# shellcheck disable=SC2016,SC2088
set -uo pipefail

SCRIPT_DIR="$(builtin cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
REPO_ROOT="$(builtin cd -- "${SCRIPT_DIR}/.." >/dev/null 2>&1 && pwd)"
WS_FILE="${CHECK_WS_FILE:-${REPO_ROOT}/shell/workspaces.sh}"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/wb-open-workspace.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

export HOME="${WORK}/home"
mkdir -p "${HOME}"
P="${HOME}/Projects"

# ── Fixture tree ──────────────────────────────────────────────────────────
mkws() { mkdir -p "$(dirname "$1")" && : > "$1"; }
mkws "${P}/workspaces/notes.code-workspace"
mkws "${P}/workspaces/lab.code-workspace"
mkws "${P}/Personal/workspaces/home-lab.code-workspace"
mkws "${P}/Personal/GitHub/workspaces/workbench.code-workspace"
mkws "${P}/Personal/GitHub/workspaces/dotfiles.code-workspace"
mkws "${P}/Acme Corp/AzureDevOps/workspaces/platform.code-workspace"
mkws "${P}/Acme Corp/GitHub/workspaces/platform.code-workspace"
mkws "${P}/Lab/workspaces/lab-a.code-workspace"
mkws "${P}/Lab/workspaces/lab-b.code-workspace"
# Never found: inside a repo (depth 4), in a hidden directory, a hidden file.
mkws "${P}/Personal/GitHub/somerepo/workspaces/deep.code-workspace"
mkws "${P}/.cache/workspaces/cached.code-workspace"
mkws "${P}/Personal/GitHub/workspaces/.old.code-workspace"
# A symlinked workspace file counts.
mkws "${HOME}/elsewhere/real.code-workspace"
ln -s "${HOME}/elsewhere/real.code-workspace" "${P}/Personal/GitHub/workspaces/linked.code-workspace"
# Extra directory, searched recursively.
mkws "${HOME}/old/workspaces/legacy.code-workspace"
mkws "${HOME}/old/workspaces/sub/nested.code-workspace"
# A second base, for git-projects-base, reached through a symlink.
mkws "${WORK}/real-alt/Client/GitLab/workspaces/alt.code-workspace"
ln -s "${WORK}/real-alt" "${HOME}/alt-base"

# VS Code stub.
mkdir -p "${WORK}/bin" "${WORK}/nocode"
cat > "${WORK}/bin/code" <<'EOF'
#!/bin/sh
printf '%s\n' "$1" > "${WS_OPENED}"
EOF
chmod +x "${WORK}/bin/code"
for t in find sort awk grep tr sed basename dirname cat sh bash zsh; do
    command -v "${t}" >/dev/null 2>&1 || continue
    ln -s "$(command -v "${t}")" "${WORK}/nocode/${t}"
done

# Core API stand-ins and per-run knobs, sourced before the file.
cat > "${WORK}/stubs.sh" <<'EOF'
log_error() { printf 'ERROR %s\n' "$*" >&2; }
log_info()  { printf 'INFO %s\n' "$*" >&2; }
_wb_availability_needs() { :; }
EOF

SHELLS="bash"
if command -v zsh >/dev/null 2>&1; then
    SHELLS="bash zsh"
else
    echo "NOTE: zsh not installed; running the bash half only"
fi

# run <shell> <snippet> — sources the stubs and the file in a clean shell,
# then runs <snippet>. Prints stdout and stderr; the exit status is the
# snippet's. _devtools_ws_have_tty and _devtools_ws_pick_read are replaced,
# so FAKE_TTY=1 stands for a terminal and FAKE_ANSWER is what is typed.
run() {
    local sh="$1" snippet="$2" flag=""
    [[ "${sh}" == "zsh" ]] && flag="-f"
    env -i HOME="${HOME}" PATH="${RUN_PATH:-${WORK}/bin:${PATH}}" \
        WS_OPENED="${WORK}/opened" FAKE_TTY="${FAKE_TTY:-0}" \
        FAKE_ANSWER="${FAKE_ANSWER:-}" \
        WORKBENCH_WORKSPACES_EXTRA_DIRS="${EXTRA:-}" \
        "${sh}" ${flag} -c ". '${WORK}/stubs.sh'
. '${WS_FILE}'
_devtools_ws_have_tty() { [ \"\${FAKE_TTY}\" = 1 ]; }
_devtools_ws_pick_read() { printf '%s\n' \"\${FAKE_ANSWER}\"; }
${PRE:-}
${snippet}" 2>&1
}

opened() { cat "${WORK}/opened" 2>/dev/null; }

# expect_open <shell> <label> <want-path> <args...>
expect_open() {
    local sh="$1" label="$2" want="$3" out rc
    shift 3
    rm -f "${WORK}/opened"
    out="$(run "${sh}" "open-workspace $*")"
    rc=$?
    if [[ "${rc}" -eq 0 && "$(opened)" == "${want}" ]]; then
        ok "${sh}: ${label}"
    else
        fail "${sh}: ${label} — rc=${rc}, opened '$(opened)', want '${want}'"
        printf '%s\n' "${out}"
    fi
}

# expect_rc <shell> <label> <want-rc> <grep-pattern> <args...> — and nothing
# opened.
expect_rc() {
    local sh="$1" label="$2" want="$3" pat="$4" out rc
    shift 4
    rm -f "${WORK}/opened"
    out="$(run "${sh}" "open-workspace $*")"
    rc=$?
    if [[ "${rc}" -eq "${want}" && -z "$(opened)" ]] && printf '%s\n' "${out}" | grep -Eq -- "${pat}"; then
        ok "${sh}: ${label}"
    else
        fail "${sh}: ${label} — rc=${rc} (want ${want}), opened '$(opened)', output:"
        printf '%s\n' "${out}"
    fi
}

GH="${P}/Personal/GitHub/workspaces"

for sh in ${SHELLS}; do
    echo "── ${sh} ──"

    # Sourcing is silent.
    out="$(run "${sh}" ":")"
    if [[ -z "${out}" ]]; then ok "${sh}: sourcing prints nothing"; else fail "${sh}: sourcing printed: ${out}"; fi

    # What is found.
    names="$(run "${sh}" '_devtools_ws_records | awk -F "$(printf "\037")" "{print \$4}" | tr "\n" " "')"
    want="lab notes AzureDevOps-platform GitHub-platform lab-a lab-b home-lab dotfiles linked workbench "
    got="$(run "${sh}" '_devtools_ws_records | awk -F "$(printf "\037")" "{ if (\$4 == \"platform\") print \$3 \"-\" \$4; else print \$4 }" | tr "\n" " "')"
    if [[ "${got}" == "${want}" ]]; then
        ok "${sh}: finds shared, Context and Context/Provider workspaces, in order"
    else
        fail "${sh}: records — got '${got}', want '${want}'"
    fi
    case " ${names} " in
        *" deep "*|*" cached "*|*" .old "*) fail "${sh}: found a workspace inside a repo, a hidden directory or a hidden file: ${names}" ;;
        *) ok "${sh}: skips repos, hidden directories and hidden files" ;;
    esac

    # One match opens without asking.
    expect_open "${sh}" "a unique name opens" "${GH}/workbench.code-workspace" workbench
    expect_open "${sh}" "matching ignores case" "${GH}/workbench.code-workspace" WORKBENCH
    expect_open "${sh}" "<context> <name>" "${P}/Personal/workspaces/home-lab.code-workspace" personal home-lab
    expect_open "${sh}" "<context with a space> <provider> <name>" "${P}/Acme Corp/GitHub/workspaces/platform.code-workspace" "'Acme Corp'" github platform
    expect_open "${sh}" "a Context with one workspace left opens" "${P}/Acme Corp/AzureDevOps/workspaces/platform.code-workspace" "'Acme Corp'" azuredevops
    expect_open "${sh}" "a symlinked workspace file opens by its link" "${GH}/linked.code-workspace" linked

    # Several matches, no terminal: the list, exit 1.
    expect_rc "${sh}" "bare, no terminal: lists, shared first" 1 '^10 workspaces:' ""
    expect_rc "${sh}" "bare list labels shared workspaces" 1 '1\) \(shared\) +lab' ""
    expect_rc "${sh}" "<context> filters" 1 '^4 workspaces in Personal:' Personal
    expect_rc "${sh}" "<context> <provider> filters" 1 '^3 workspaces in Personal/GitHub:' Personal GitHub
    expect_rc "${sh}" "a Context wins over a workspace of the same name" 1 '^2 workspaces in lab:' lab
    expect_rc "${sh}" "a name in several Contexts lists them" 1 'Acme Corp/GitHub +platform' platform

    # Several matches, a terminal: pick one.
    FAKE_TTY=1 FAKE_ANSWER=2 expect_open "${sh}" "picking 2 opens the second" "${P}/Acme Corp/GitHub/workspaces/platform.code-workspace" platform
    FAKE_TTY=1 FAKE_ANSWER=02 expect_open "${sh}" "a leading zero is fine" "${P}/Acme Corp/GitHub/workspaces/platform.code-workspace" platform
    FAKE_TTY=1 FAKE_ANSWER="" expect_rc "${sh}" "Enter cancels" 0 'Open which|workspaces' platform
    FAKE_TTY=1 FAKE_ANSWER=x expect_rc "${sh}" "a non-number is refused" 2 "isn't a number" platform
    FAKE_TTY=1 FAKE_ANSWER=9 expect_rc "${sh}" "an out-of-range number is refused" 2 "isn't on the list" platform

    # Errors.
    expect_rc "${sh}" "an unknown word" 1 "no Context or workspace named 'nope'" nope
    expect_rc "${sh}" "an unknown Context" 1 "no Context named 'nope'" nope x
    expect_rc "${sh}" "an unknown second word" 1 "'Personal' has no Provider or workspace named 'nope'" Personal nope
    expect_rc "${sh}" "an unknown three-word path" 1 "no workspace 'nope' in Personal/GitHub" Personal GitHub nope
    expect_rc "${sh}" "four words" 2 "at most" a b c d
    expect_rc "${sh}" "an unknown option" 2 "unknown option" --bogus
    expect_rc "${sh}" "--help" 0 "^Usage: open-workspace" --help
    RUN_PATH="${WORK}/nocode" expect_rc "${sh}" "no VS Code" 1 "not installed" workbench

    # Extra directories: ~ expanded, searched recursively, a missing one skipped.
    EXTRA="~/old/workspaces:/does/not/exist" expect_open "${sh}" "an extra directory is searched" "${HOME}/old/workspaces/legacy.code-workspace" legacy
    EXTRA="~/old/workspaces" expect_open "${sh}" "an extra directory is searched recursively" "${HOME}/old/workspaces/sub/nested.code-workspace" nested
    EXTRA="~/old/workspaces" expect_rc "${sh}" "extra directories list last, by directory" 1 '12\) ~/old/workspaces/sub +nested' ""

    # The projects base: workbench-git's when it answers, else ~/Projects.
    PRE="git-projects-base() { printf '%s\n' \"\${HOME}/alt-base\"; }" \
        expect_open "${sh}" "git-projects-base is used, through a symlink" "${HOME}/alt-base/Client/GitLab/workspaces/alt.code-workspace" alt
    PRE="git-projects-base() { return 1; }" \
        expect_open "${sh}" "a failing git-projects-base falls back to ~/Projects" "${GH}/workbench.code-workspace" workbench
    PRE="HOME='${WORK}/empty-home'" \
        expect_rc "${sh}" "no workspaces at all" 1 "no \*\.code-workspace files found" ""

    # Completion.
    c1="$(run "${sh}" '_devtools_ws_complete 1 open-workspace ""')"
    if printf '%s\n' "${c1}" | grep -qx "Personal	context" \
        && printf '%s\n' "${c1}" | grep -qx "Acme Corp	context" \
        && printf '%s\n' "${c1}" | grep -qx "workbench	Personal/GitHub" \
        && printf '%s\n' "${c1}" | grep -qx "notes	workspace" \
        && [[ "$(printf '%s\n' "${c1}" | grep -c '^platform	')" -eq 1 ]]; then
        ok "${sh}: completion, word 1: Contexts and names, each once"
    else
        fail "${sh}: completion word 1:"; printf '%s\n' "${c1}"
    fi
    c2="$(run "${sh}" '_devtools_ws_complete 2 open-workspace personal ""')"
    if printf '%s\n' "${c2}" | grep -qx "GitHub	provider" \
        && printf '%s\n' "${c2}" | grep -qx "home-lab	Personal" \
        && ! printf '%s\n' "${c2}" | grep -q "^platform"; then
        ok "${sh}: completion, word 2: that Context's Providers and names"
    else
        fail "${sh}: completion word 2:"; printf '%s\n' "${c2}"
    fi
    c3="$(run "${sh}" '_devtools_ws_complete 3 open-workspace Personal GitHub ""' | tr '\n' ' ')"
    if [[ "${c3}" == "dotfiles linked workbench " ]]; then
        ok "${sh}: completion, word 3: names in that Context/Provider"
    else
        fail "${sh}: completion word 3: '${c3}'"
    fi
    c4="$(run "${sh}" '_devtools_ws_complete 1 open-workspace -')"
    if [[ "${c4}" == "--help" ]]; then ok "${sh}: completion offers --help"; else fail "${sh}: completion of '-': '${c4}'"; fi

    # Registered with core's completion when core has it.
    reg="$(env -i HOME="${HOME}" PATH="${PATH}" "${sh}" -c "
workbench_complete() { printf 'registered %s\n' \"\$*\"; }
. '${WORK}/stubs.sh'; . '${WS_FILE}'" 2>&1)"
    if [[ "${reg}" == "registered _devtools_ws_complete open-workspace" ]]; then
        ok "${sh}: registers completion with workbench_complete"
    else
        fail "${sh}: completion registration: '${reg}'"
    fi
done

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
else
    echo "${FAILED} of ${check_no} checks failed."
    exit 1
fi
