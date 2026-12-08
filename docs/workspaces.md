# Workspaces

This page covers `open-workspace`, which finds a VS Code workspace file by Context and Provider and opens it. Read it when you keep several `*.code-workspace` files and want to open one by name.

## The problem

A VS Code workspace is a `*.code-workspace` file that opens several folders together, for example an API and its web front end. You make a few of them, then you stop remembering where they are. You end up with `code ~/Projects/Acme/GitHub/workspaces/platform.code-workspace` in your history, or a "recent" list that has forgotten the one you want.

If you already use [workbench-git projects](https://github.com/GingerGraham/workbench-git/blob/main/docs/projects.md), your folders follow a pattern: `~/Projects/<Context>/<Provider>/`. A Context is a person or employer, such as `Personal` or `Acme`. A Provider is where the code is hosted, such as `GitHub` or `AzureDevOps`. `open-workspace` uses that same pattern, so the folder a workspace sits in tells it which Context and Provider it belongs to.

You do not need workbench-git to use it. The Context and Provider come from folder names.

## How it works

You keep workspace files in folders named `workspaces`, at one of three levels under your projects folder:

```text
~/Projects/workspaces/                         shared by every Context
~/Projects/Personal/workspaces/                one Context
~/Projects/Acme/GitHub/workspaces/             one Context and one Provider
~/Projects/Acme/AzureDevOps/workspaces/
```

A workspace file is plain JSON. Paths inside it are relative to the folder the file is in, so `..` reaches the Provider folder:

```json
{
  "folders": [
    { "path": "../platform-api" },
    { "path": "../platform-web" }
  ]
}
```

Save that as `~/Projects/Acme/GitHub/workspaces/platform.code-workspace`. Its name is `platform`, its Context is `Acme` and its Provider is `GitHub`.

The projects folder is the one workbench-git reports (`projects_base` in your projects file), and `~/Projects` when workbench-git is not installed. If you set a different `projects_base` and `yq` is not installed, workbench-git cannot read it, and `open-workspace` searches `~/Projects` instead. Install it with `wb tools install yq`, which workbench-git provides.

What is searched, exactly:

- Only folders named `workspaces`, directly under the projects folder, under a Context, or under a Provider. A `workspaces` folder inside a repository is not searched.
- Only the files directly in a `workspaces` folder, not in subfolders of it.
- Files and folders whose names start with a dot are skipped. Symbolic links are followed.

## Commands

### `open-workspace`

```text
open-workspace
open-workspace <context>
open-workspace <name>
open-workspace <context> <provider>
open-workspace <context> <name>
open-workspace <context> <provider> <name>
```

Matching ignores case, so `acme`, `ACME` and `Acme` are the same. `open-workspace --help` prints the usage.

With no arguments, it lists every workspace and asks which to open:

```text
$ open-workspace
6 workspaces:
   1) (shared)                     notes
   2) Acme/AzureDevOps             platform
   3) Acme/GitHub                  platform
   4) Acme/GitHub                  website
   5) Personal                     homelab
   6) Personal/GitHub              workbench

Open which? [1-6, Enter to cancel]:
```

The list is in this order: shared workspaces, then by Context, Provider and name. Type a number to open one. Press Enter to cancel, which is not an error. Anything that is not a number on the list is an error.

Words you give narrow the list. When they leave exactly one workspace, it opens without asking:

```sh
open-workspace acme                    # the Acme Context: list its workspaces
open-workspace website                 # one workspace named website: open it
open-workspace acme github             # Acme/GitHub: list its workspaces
open-workspace acme platform           # a workspace named platform in Acme
open-workspace acme github platform    # exactly that one
```

How the words are read:

- **One word** is a Context if one has that name, otherwise a workspace name. A Context wins over a workspace with the same name. To reach that workspace, pick it from the full list.
- **Two words**: the first is a Context. The second is a Provider of that Context if it has one by that name, otherwise a workspace name.
- **Three words** are Context, Provider and name.
- **More than three** is an error.

Every time it opens something, it says what, in which editor, and from where:

```text
Opening platform (Acme/GitHub) in code: ~/Projects/Acme/GitHub/workspaces/platform.code-workspace
```

It always says this because VS Code gives no sign of its own when the workspace is already open in a window (it only brings that window forward), or when the window opens on another desktop.

When something does not match, the message names the word that failed:

| You ran | Message ends |
|---|---|
| `open-workspace nothing` | `no Context or workspace named 'nothing'` |
| `open-workspace acme nothing` | `'acme' has no Provider or workspace named 'nothing'` |
| `open-workspace acme github nothing` | `no workspace 'nothing' in acme/github` |
| `open-workspace` with no files anywhere | `no *.code-workspace files found under <folder>` |

If there is no terminal to ask in, for example when it runs from a script, it prints the list and stops with an error that suggests a more specific command. It never guesses.

### Tab completion

Press Tab after `open-workspace`. The first word completes to Contexts and workspace names. After a Context, the next word completes to its Providers and workspace names. After a Context and Provider, it completes to workspace names.

## Choosing the editor

`open-workspace` uses `code`. It uses `code-insiders` only when `code` is not installed, so installing Insiders to try it does not change which one opens.

To choose, set `WORKBENCH_WORKSPACE_EDITOR` in `settings.sh` (`wb settings edit`). Any command that opens a `*.code-workspace` file given as its only argument works: `code-insiders`, `codium`, `cursor`.

```sh
WORKBENCH_WORKSPACE_EDITOR=code-insiders
```

For one call only:

```sh
WORKBENCH_WORKSPACE_EDITOR=code-insiders open-workspace workbench
```

Two rules protect you from a typo:

- If the editor you name is not installed, `open-workspace` says so. It does not fall back to another editor.
- The value must be a plain command name. A value with spaces or a leading `-`, such as `code --new-window`, is refused rather than run. Put options in a small script of your own and name that.

With no editor installed at all, the command reports that Visual Studio Code is not installed. `wb functions` then lists `open-workspace` under "available once tooling is installed", with what it needs.

## Workspaces kept elsewhere

For workspace files outside the projects folder, list their folders in `settings.sh`, separated by colons. A leading `~` is expanded:

```sh
WORKBENCH_WORKSPACES_EXTRA_DIRS="~/Development/workspaces:/srv/shared/workspaces"
```

Each folder is searched in full, including its subfolders, and a folder that does not exist is skipped. These workspaces have no Context or Provider. They are listed last, and the list shows the folder instead:

```text
   7) ~/Development/workspaces/deep/er legacy
```

They match by name, so `open-workspace legacy` opens it. They never match a Context or Provider word.

## Files and undoing it

`open-workspace` creates and changes nothing on disk. Your workspace files are yours. To stop using it, stop calling it, or run `wb remove devtools`.

## Related

- [Projects](https://github.com/GingerGraham/workbench-git/blob/main/docs/projects.md) in workbench-git: how Contexts, Providers and the projects folder are set up.
- [Languages](languages.md): the other thing this module does for your editor and shell.
- [Reference](reference.md#settings): every setting.
- Moved from workbench-shell: see its [upgrading page](https://github.com/GingerGraham/workbench-shell/blob/main/docs/upgrading.md).
