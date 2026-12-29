# apply.sh for callers

`apply.sh` installs, updates or checks single items on Ubuntu 24.04 or later.
It is made to be started by another program, for example from Windows:

```text
wsl.exe --distribution <name> --user root --exec bash <copy>/apply.sh --user sam --items kubectl,helm,node --events
```

## Options

| Option | Meaning |
|---|---|
| `--items a,b,c` | The items. An unknown id is an error before anything changes |
| `--user NAME` | Whose home folder to use. Needed as root |
| `--events` | Print event lines, and never ask for anything |
| `--dry-run` | Say what would be installed |
| `--check` | Say what is installed |
| `--update` | Update the items that are installed, and install nothing new |
| `--node-version V` | `lts` (default), `latest`, `26` or `26.15.1` |
| `--python-version V` | `latest`, `3.13` (default) or `3.13.2` |
| `--dotfiles-url URL` | Needed for `dotfiles`. An https or ssh address |
| `--git-user-name NAME`, `--git-user-email EMAIL` | For `git-identity` |
| `--list` | Print the known ids, one per line, and stop |

`--dry-run`, `--check` and `--update` exclude each other.
Without one of them, the items are installed.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | Finished. No item failed |
| 1 | Wrong use, an unsupported system, another run for the same user, or interrupted |
| 2 | Finished, and at least one item is `failed` or `needs-admin` |

Wrong use is found before the first event and before any change.

## Events

With `--events`, these lines appear on standard output, each complete on one line:

```text
@@BOOTSTRAP_PLAN@@{"items":["mise","kubectl"]}
@@BOOTSTRAP_ITEM_START@@{"id":"kubectl"}
@@BOOTSTRAP_ITEM_DONE@@{"id":"kubectl","status":"installed","message":"","version":"1.36.2"}
```

- Every item in the plan gets exactly one `ITEM_DONE`, unless the run is interrupted. Then the current item is `failed`, and later ones get no line.
- The plan can hold items you did not ask for, because others need them. In the example that is `mise`.
- `version` is `null` when it is not known. `message` is a short sentence for people, or empty.
- Every other line is log text. The output of tools is indented, so it cannot be mistaken for an event.
- During long steps a line appears at least every ten seconds or so.

| Status | When |
|---|---|
| `installed` | Installed by this run and verified. With `--check`: it is there |
| `already-present` | Nothing to do. A message says so if your value or another source was kept |
| `updated` | `--update` changed the version |
| `planned` | `--dry-run` would install it |
| `skipped` | It does not apply here, or something it needs failed. The message says which |
| `needs-admin` | It needs root, and there is none without a password |
| `failed` | The message has the reason. The log above it has the tool's own output |
| `missing` | `--check`: it is not there |
| `unknown` | `--check`: it could not be decided, for example because the program does not run |

Programs of Windows, below `/mnt/`, never count as installed.

## Promises

- As root it does system steps itself, and everything in the home folder as the named user.
- It only reads its own folder. It needs no `.git`, no execute permission, no terminal, no environment and no special current directory.
- It does not overwrite a value or a file of the user. Before it changes a file, it keeps a copy next to it, and something it replaces is moved aside next to it.
  Each backup gets one line with absolute paths, printed after the backup exists. Each file it creates outside a package or tool gets one after it was written:

  ```text
  Backed up /home/sam/.bashrc to /home/sam/.bashrc.20261228221233.bak
  Created /home/sam/.config/starship.toml
  ```

  Both can have spaces in front. They appear with and without `--events`.
- When it gets SIGTERM, SIGHUP or SIGINT, or when nobody reads its output any more, it stops. A package that is being unpacked is finished first, so that apt stays usable.
- After an interruption the same command continues, and `--check` does not report a half-installed item as installed.
- One run per user at a time.
- Do not put secrets in the options, because every user can read the arguments of a process. An https address with a password is refused.

## Items that need explaining

- `chrome-link` lets programs in WSL reach the Chrome of Windows, for agents that use a browser. It needs mirrored networking and remote debugging in Chrome. Any program of that user can then control the signed-in browser, so only install it when the user asks.
- `docker-engine` adds the user to the `docker` group, which is as powerful as root. It is skipped when Docker Desktop is connected to this distribution.
- `gcloud` comes with `gke-gcloud-auth-plugin`, which `kubectl` needs for Google clusters. A `gcloud` that was installed in another way is left alone, and the message names the command that adds the plugin.
- `git-credentials` uses the credential manager of Git for Windows. It is skipped outside WSL, or when Git for Windows is not found.
- `starship`, `direnv`, `fzf` and `zoxide` do nothing until a shell starts them. They get a line in one marked block of `~/.bashrc` and `~/.zshrc`, when those files exist.
  A tool that the user already starts there is left alone, and so is a line that was turned into a comment, a file that is a link, and a tool that did not come from mise.
  `--check` reports a tool without its line as `missing`.
- `vscode-command` writes `~/.local/bin/code`, which opens Linux folders in VS Code on Windows, and adds the WSL extension to VS Code there. It is skipped outside WSL, or when VS Code is not found on Windows. Another `code` command is left alone.
- `agent-sandbox` installs what Claude Code and others use to limit commands. The message says so when the system does not let normal users create sandboxes.
