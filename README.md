<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/ipile-logo-dark.svg"/>
    <img src="docs/assets/ipile-logo.svg" alt="ipile" width="300"/>
  </picture>
</p>

<h3 align="center">Machine bootstrap and git completion.</h3>

<p align="center">
  Toolchains · Git identities · Signing that verifies · Hooks that chain · Dry run and backups<br/>
  <b>One command that takes a machine from wherever it is to a working development setup, one skippable step at a time.</b>
</p>

<p align="center">
  <a href="https://github.com/Zunetra/ipile/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/Zunetra/ipile?color=016630&label=release"/></a>
  <a href="https://github.com/Zunetra/ipile/actions/workflows/release.yml"><img alt="Release workflow" src="https://github.com/Zunetra/ipile/actions/workflows/release.yml/badge.svg"/></a>
  <a href="./LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-blue.svg"/></a>
  <img alt="bash 3.2+" src="https://img.shields.io/badge/bash-3.2%2B-4EAA25.svg?logo=gnubash&logoColor=white"/>
  <img alt="Linux and macOS" src="https://img.shields.io/badge/platform-Linux%20%7C%20macOS-555555.svg?logo=linux&logoColor=white"/>
  <img alt="Node 24 LTS" src="https://img.shields.io/badge/node-24%20LTS-339933.svg?logo=nodedotjs&logoColor=white"/>
  <img alt="pnpm 12" src="https://img.shields.io/badge/pnpm-12.x-F69220.svg?logo=pnpm&logoColor=white"/>
  <img alt="shellcheck clean" src="https://img.shields.io/badge/shellcheck-0%20findings-brightgreen.svg"/>
  <img alt="SHA256 verified downloads" src="https://img.shields.io/badge/downloads-SHA256%20verified-0A7BBB.svg"/>
</p>

```sh
curl -fsSL https://github.com/Zunetra/ipile/releases/latest/download/installer.sh | sh
ipile
```

`ipile` is Yoruba for _foundation_. Plain ASCII everywhere a machine
reads it, never the diacritic form. The workspace scaffolder and task
runner is a separate tool, [culm](https://github.com/Zunetra/culm).

> **Replaces `dev-setup.sh` and `git-multiple-accounts.sh`.** The two
> monolithic scripts became twelve independent modules. Everything is
> skippable, re-runnable, and reachable on its own. See
> [Migrating from dev-setup.sh](#migrating-from-dev-setupsh).

---

## Table of contents

- [What it is](#what-it-is)
- [How it works](#how-it-works)
- [Features](#features)
- [Requirements](#requirements)
- [Install](#install)
- [Using it](#using-it)
- [Command reference](#command-reference)
- [Environment variables](#environment-variables)
- [The modules](#the-modules)
- [Pinned versions](#pinned-versions)
- [Git accounts](#git-accounts)
- [Safety](#safety)
- [Architecture](#architecture)
- [Repository layout](#repository-layout)
- [Local development](#local-development)
- [Build and release](#build-and-release)
- [Troubleshooting](#troubleshooting)
- [Migrating from dev-setup.sh](#migrating-from-dev-setupsh)
- [Contributing](#contributing)
- [Organisation](#organisation)
- [Licence](#licence)

## What it is

A set of bash modules behind one command. Each module is a self contained
unit that knows four things about itself: what it changes, whether it is
already applied, how to apply it, and how to prove it worked.

That last part is what makes ipile flexible. It reads your machine
first. If git is already configured the way you like it, the git modules
report themselves as done and never ask. If you only want to add another
GitHub account, `ipile git accounts` goes straight there and touches
nothing else.

Two things follow from that:

- **Nothing happens without a prompt in front of it.** Every module is
  offered, and skipping moves to the next one.
- **Re-running is safe.** Existing keys are reused, existing config
  blocks are detected before being appended, and every file is backed up
  before it is overwritten.

## How it works

```mermaid
flowchart TD
    A["curl installer.sh | sh"] --> B[Download ipile.tar.gz]
    B --> C{Matches SHA256SUMS?}
    C -- no --> X[Refuse to install]
    C -- yes --> D["Unpack to ~/.ipile<br/>link ~/.local/bin/ipile"]
    D --> E[ipile]
    E --> F[Next module]
    F --> G["detect()"]
    G -- already applied --> N[Reported as done]
    G -- missing or partial --> H{Prompt}
    H -- skip --> N
    H -- yes --> I["apply()<br/>every write backed up first"]
    I --> J["verify()"]
    J --> N
    N --> F
```

Every write goes through one helper, so `--dry-run` shows the whole run
without touching the machine, and `ipile restore` can put any overwritten
file back.

## Features

### Toolchains

- Rust through rustup, with rustfmt and clippy, updating in place if
  rustup is already there
- Node through nvm, pinned to a major and set as the default alias
- Corepack, pnpm and yarn
- System build tools through **apt, dnf, pacman, apk, zypper or brew**,
  so Debian, Ubuntu, Fedora, Arch, Alpine, openSUSE and macOS all work

### Git identity

- One identity, or many, one per remote, with no manual switching
- ed25519 keys, **optionally passphrase protected**
- Key registration as **both** an authentication key and a signing key,
  automatically through the `gh` CLI when it is authenticated
- `~/.ssh/allowed_signers` written, so signed commits actually verify
- Non GitHub hosts as a per profile field: GitLab, Bitbucket, Gitea and
  self hosted instances
- Drift detection across all four sources a profile lives in, with repair
- Every prompt validated as you type, with a paste-the-URL-if-you-have-it
  username field and a "did you mean github.com?" catch for host typos

### Several accounts in one repository

- `gremote add <name> <url>`, so `origin` can push as work and `fork` can
  push as personal, from the same checkout
- `gremote list`, showing every remote, the identity behind it, and who
  the repository actually commits as
- `pre-push` warns when the commits going out were authored by a
  different identity than the remote you are pushing to
- `gitprofile use <alias>`, one command to correct a repository whose
  identity was guessed wrong

### Everyday helpers

- `gclone`, which clones through the right identity and bakes the alias
  into that repository
- `gitprofile`, to list profiles and override one for a single shell
- All of them live in one marked block in each rc file, refreshed
  automatically the first time ipile runs after an update, so fixes reach
  you without reinstalling. Copies written by older versions are retired,
  unless you edited them
- `git whoami`, plus ten more aliases
- Sixteen global hook types, each chaining to the repository's own hook
  so husky, lefthook and commitlint keep working, `post-rewrite` and
  `pre-merge-commit` included

### Sensible git defaults

- 30 global settings written with `git config --global`, nothing hidden
  in a file ipile owns
- Histogram diffs, `zdiff3` conflict markers, rerere with autoupdate,
  autostash on both rebase and merge
- `transfer.fsckObjects` and `fetch.fsckObjects`, so malformed or
  malicious objects are rejected rather than fetched
- A mistyped command is **suggested, never run for you**
- **Version gated**: anything your git is too old for falls back or is
  skipped, so an old distro gets a working config rather than one that
  fails mid-merge
- Entirely optional. Skip the module and your git behaviour is untouched

### Safe to re-run

- `--dry-run` on every write path, provably creating zero files
- A timestamped backup of every file before it is overwritten, and
  `ipile restore` to put them back
- A transcript of every run
- SHA256 verification on install and update
- Idempotent: a second run adds no duplicate config, aliases or shell
  functions
- Nothing you typed is silently corrected: a questionable value is shown
  back and confirmed, never rewritten behind your back

### Diagnostics

- `ipile status`, a read only table of what is set up
- `ipile doctor`, which verifies rather than assumes: that signing
  verifies, that each hook chains, that no profile has drifted

## Requirements

| Requirement                | Note                                            |
| -------------------------- | ----------------------------------------------- |
| **bash 3.2 or newer**      | macOS's stock bash works                        |
| **Linux or macOS**         | apt, dnf, pacman, apk, zypper or brew           |
| **`curl`**                 | Install, update, and the remote installers      |
| **`ssh` and `ssh-keygen`** | Keys, agent, connection test                    |
| **`sudo`** on Linux        | Only for the `system` and `git-install` modules |

Running as root is detected and needs an explicit confirmation. WSL is
detected and warned about, because its ssh-agent does not persist across
terminal restarts. Windows outside WSL is not supported.

Node is **not** a requirement. ipile is bash. `package.json` in this
repository is a script runner for people working on ipile, nothing more.

## Install

```sh
curl -fsSL https://github.com/Zunetra/ipile/releases/latest/download/installer.sh | sh
```

The installer downloads the tarball, **verifies it against a published
SHA256 checksum**, unpacks it into `$HOME/.ipile`, and symlinks one
executable onto your `PATH`. A checksum mismatch aborts the install.

**On Windows**, ipile runs inside WSL, not in PowerShell or Git Bash. In
PowerShell, as Administrator:

```powershell
wsl --install
```

Restart when asked, open **Ubuntu** from the Start menu, and run the
`curl` command above in that terminal. Keep projects under `~/Projects`
inside Linux rather than `/mnt/c/`, where git is much slower.

Then restart your shell and run:

```sh
ipile
```

### What lands on disk

```
$HOME/.ipile/
├── bin/ipile              The dispatcher, the only thing on your PATH
├── lib/
│   ├── core/              Shared: ui, os, fs, state, identity, registry
│   ├── modules/           One file per unit of work
│   ├── assets/            The config files, as files
│   ├── doctor.sh
│   └── update.sh
├── var/                   State, run logs, backups. Survives updates
└── VERSION

$HOME/.local/bin/ipile     Symlink
```

Running the one liner again on a machine that already has ipile changes
nothing. Like rustup, it prints the installed version and, if a newer
one is published, tells you to run `ipile update`. To reinstall over the
top, for example to repair an install that cannot update itself:

```sh
curl -fsSL https://github.com/Zunetra/ipile/releases/latest/download/installer.sh | IPILE_FORCE_INSTALL=1 sh
```

Nothing is installed system wide. `sudo` is only used later, by the
`system` module, for your package manager.

### Uninstall

```sh
ipile uninstall             # shows the list, asks once
ipile uninstall --dry-run   # show the list, change nothing
ipile uninstall --purge     # also ipile's managed config and its logs
```

It removes **ipile itself**: `~/.ipile`, the `ipile` command, the shell
helper block, and ipile's global hooks, unsetting `core.hooksPath` when
nothing else lives in that folder.

It keeps **your accounts**, because they are plain ssh and git
configuration that work without ipile: SSH keys (always, even with
`--purge`), profile `Host` blocks, `~/.gitconfig-*`, `~/.gitidentities`,
`allowed_signers`, and anything a module installed. `--purge` also removes
the default block, the `includeIf` rules and `~/.config/ipile`, keeping a
backup in `~/ipile-uninstall-backup`.

The PATH line the installer added is asked about separately and kept by
default, since other tools install into `~/.local/bin` too.

### Homebrew and .deb

```sh
brew install zunetra/tap/ipile                       # macOS and Linuxbrew
sudo apt install ./ipile_1.0.3_all.deb               # from the release page
```

A packaged ipile lives where only root or Homebrew can write, so its state,
logs and backups go to `~/.local/state/ipile`. `ipile update` points at
`brew upgrade` or the release page instead of replacing files the package
manager owns, and `ipile uninstall` tells you to remove the package itself
afterwards.

## Using it

Three ways in, all running the same modules.

```sh
ipile                             # menu, pick what you want
ipile git accounts                # jump straight to one module
ipile run --only rust,node --yes  # non interactive, for CI
```

### Worked examples

**See the whole plan before anything happens.**

```sh
ipile run --dry-run
```

Every write announces itself instead of happening:

```
→ Writing /home/you/.gitignore_global
[dry-run] backup /home/you/.gitignore_global -> ~/.ipile/var/backups/20260815-064138/
[dry-run] write /home/you/.gitignore_global (mode 644)
[dry-run] git config --global core.excludesfile /home/you/.gitignore_global
```

**Add a work GitHub account to a machine that already has a personal
one.**

```sh
ipile git accounts
```

It prints what already exists, asks how many **new** accounts you want,
and never touches the profiles already there.

**Set up a fresh CI runner, unattended.**

```sh
ipile run --only rust,node,pkgmanagers --yes
```

**Configure everything except the editor and formatter configs**, because
you keep your own.

```sh
ipile run --skip dotfiles
```

**Undo a run.**

```sh
ipile restore                 # list the runs
ipile restore 20260814-212711 # put that run's files back
```

## Command reference

| Command                  | What it does                                |
| ------------------------ | ------------------------------------------- |
| `ipile`                  | Interactive menu, with a status table first |
| `ipile run [options]`    | Run modules                                 |
| `ipile <module>`         | Run exactly one module                      |
| `ipile status`           | What is set up, changes nothing             |
| `ipile doctor`           | Verify everything, changes nothing          |
| `ipile restore [run-id]` | List or restore a backup                    |
| `ipile update`           | Update ipile itself, checksum verified      |
| `ipile version`          | Print the version                           |
| `ipile git accounts`     | Add, rename, repair accounts, pick default  |
| `ipile git keys`         | Every SSH key and what uses it, read only   |
| `ipile git keys --test`  | Also log in through each alias, show who    |
| `ipile git default [a]`  | Switch the default, commits and pushes      |
| `ipile git sync`         | Apply hand edits to the profiles file       |
| `ipile export [file]`    | Write your accounts to a file, no keys      |
| `ipile import <file>`    | Set up accounts from an exported file       |
| `ipile uninstall`        | Remove ipile, keep keys and accounts        |
| `ipile git use [a]`      | Switch accounts for now, keep the default   |
| `ipile config status`    | Config repo: what is in place, uncommitted  |
| `ipile config pull`      | Pull the config repo, place anything new    |
| `ipile plan`             | The whole run as a dry run                  |

### Run options

| Option         | Effect                                   |
| -------------- | ---------------------------------------- |
| `--only a,b,c` | Run only these modules                   |
| `--skip a,b,c` | Run everything except these              |
| `--yes`        | Take every default, never prompt. For CI |
| `--dry-run`    | Print every change, make none            |

`--dry-run` is honoured by every write in the codebase, because they all
go through one wrapper. It creates no files, not even a state file.

### Exit codes

| Code | Meaning                                                                                                                    |
| ---- | -------------------------------------------------------------------------------------------------------------------------- |
| `0`  | Everything asked for succeeded, or was skipped                                                                             |
| `1`  | A module failed, or the command could not start: unknown module, unsupported OS, a refused confirmation, a failed download |

**A failed module does not abort the run**, because one broken step must
not cost you the other nine. The run continues, reports
`Finished, with failures.`, points at `ipile doctor`, and then **exits
`1`**, so `ipile run --yes` fails a CI pipeline the way it should.

Two deliberate exceptions:

- **`--dry-run` always exits `0`.** It changed nothing, so there is
  nothing to have failed.
- **`ipile doctor` always exits `0`**, even when it finds problems. It
  reports rather than gates, and exiting non-zero would kill a shell
  running under `set -e` that only wanted to read the output.

## Environment variables

```sh
# Where the installer and the update check fetch from. Set it to run
# your own mirror, or to test a release before publishing it.
IPILE_BASE_URL="https://github.com/Zunetra/ipile/releases/latest/download"

# Where state, run logs and backups live. Defaults to $IPILE_HOME/var.
# Point it elsewhere to keep the install directory read only.
IPILE_VAR="$HOME/.ipile/var"

# Any value makes the installer reinstall over an existing ~/.ipile
# instead of pointing at ipile update. var/ survives either way.
IPILE_FORCE_INSTALL=1

# Any value disables colour, per no-color.org. Colour is also dropped
# automatically when stdout is not a terminal, so piping is already clean.
NO_COLOR=1
```

Everything else prefixed `IPILE_` is internal, set by the dispatcher and
exported to the modules. Setting it yourself is unsupported and mostly
ineffective: `IPILE_DRY_RUN` and `IPILE_ASSUME_YES` are reset from the
command line flags on every run.

## The modules

Seventeen, run in this order. Your shell and editor setup comes before the
toolchains, so nvm and cargo write into a shell file that is already
wired up. Dependencies come before dependents.

```mermaid
flowchart LR
    gi[git-install] --> cf[config-files]
    gi --> gid[git-identity]
    gi --> gac[git-accounts]
    gi --> gh[git-hooks]
    gi --> gg[git-globals]
    gi --> df[dotfiles]
    nd[node] --> pm[pkgmanagers]
    nd --> gd[guard]
    sy[system]
    ub[ubuntu]
    ws[workspace]
    sh[shell]
    ed[editor]
    rs[rust]
    cl[cleanup]
```

An arrow points from a module to the ones that declare it in
`MODULE_NEEDS`. The rest stand alone.

| Module         | What it changes                                                        |
| -------------- | ---------------------------------------------------------------------- |
| `system`       | System packages and build tools                                        |
| `ubuntu`       | `upgrade-ubuntu`: repair or reinstall the desktop, never snapd/Firefox |
| `git-install`  | Git itself                                                             |
| `workspace`    | Your projects folder, created once; optional folder per git account    |
| `config-files` | Your dotfiles from your own git repo, linked into place                |
| `shell`        | zsh, the login shell, ipile's shell file, history and a git prompt     |
| `editor`       | Neovim from the official release (checksum pinned), vim, ripgrep, fd   |
| `git-identity` | One identity: name, email, SSH key, signing                            |
| `git-accounts` | Several identities, one per remote                                     |
| `git-hooks`    | Global hooks, plus `gclone`, `gremote` and `gitprofile`                |
| `git-globals`  | A recommended or minimal preset, your editor, 22 aliases               |
| `rust`         | rustup, the stable toolchain, rustfmt, clippy                          |
| `node`         | nvm, then Node 24 as the default, per [the manifest](#pinned-versions) |
| `pkgmanagers`  | Corepack, pnpm, yarn                                                   |
| `dotfiles`     | VS Code, Prettier, solhint, lint-staged, gitignore                     |
| `guard`        | dev-guard scanner, npm hardening, an opt-in daily sweep                |
| `cleanup`      | Disk reclaim from caches and build artifacts, manual or scheduled      |

### Your config repo

Keep your dotfiles in a git repo, with one folder that mirrors your home
folder, and `config-files` puts them in place:

```text
config-files/
└── Config/                 the only folder ipile fetches
    ├── .zshrc              -> ~/.zshrc
    ├── .vimrc              -> ~/.vimrc
    └── .config/nvim/       -> ~/.config/nvim
```

```ini
# ~/.config/ipile/profiles, asked for once
[config]
    repo = https://github.com/you/config-files.git
    folder = Config
    path = ~/Projects/config-files
```

- **Only that folder arrives.** A partial clone downloads the contents of
  `Config/` alone, so skills, notes or anything else in the repo never
  reach the machine. An existing clone at that path is used as it is
- **Files are linked**, so editing `~/.config/nvim` edits the repo copy,
  ready to commit. Whatever is replaced is backed up first, after you see
  the list. A folder that already exists at home is walked into rather
  than replaced, so files that are only at home survive
- **git's config and `~/.ssh/config` are never linked.** ipile writes into
  both, and those writes would land in your repo. They get an `[include]`
  and an `Include` that read the repo's copies instead
- `ipile config status` lists what is in place and what in the repo is not
  committed yet. `ipile config pull` pulls and places anything new.
  `ipile uninstall` turns every link back into a real file first

### Shell and editor

Everything ipile adds to a shell lives in its own file,
`~/.config/ipile/shell.zsh` and `shell.bash`: the PATH for every toolchain
it installs, nvm, cargo, and the git helpers. Your `.zshrc` and `.bashrc`
load it with one guarded line:

```sh
[ -f "$HOME/.config/ipile/shell.zsh" ] && . "$HOME/.config/ipile/shell.zsh"
```

ipile writes that line itself into an rc file it owns. An rc file that is
a link into your config repo is never written to: ipile shows you the line
to add once, and nvm and rustup are installed with their own rc editing
switched off. That is also why switching from bash to zsh no longer loses
pnpm, nvm or cargo: they are set up once, for both shells.

History, completion and a git-aware prompt are added only for a shell
whose rc file ipile owns, never over the setup you keep in your repo.
`shell` offers to make zsh your login shell, defaulting to yes.

Every module implements the same four functions, which is what makes the
menu, `status`, `doctor` and `--dry-run` all work without special cases:

```bash
describe()   # what this changes on your machine
detect()     # 0 = already applied, 1 = not applied, 2 = partial
apply()      # do it
verify()     # 0 = provably working. doctor calls this too
```

A module may also declare `MODULE_NEEDS`, and the runner pulls those in
automatically. `ipile git accounts` on a machine with no git installs git
first rather than walking you through generating keys and then failing on
the first `git config`. A dependency that is already satisfied is noted
and skipped, not re-run.

Because `doctor` calls the same `verify()` the installer does, the
diagnostic and the installer can never disagree about what "installed"
means.

## Pinned versions

Everything ipile installs at a fixed version is declared in one file,
`lib/manifest.sh`. Read it to know exactly what will land on your
machine.

| Variable               | Value     | What it pins                                     |
| ---------------------- | --------- | ------------------------------------------------ |
| `IPILE_NODE_VERSION`   | `24`      | Node major, installed and set as the nvm default |
| `IPILE_NVM_VERSION`    | `v0.40.8` | The nvm installer, fetched by tag                |
| `IPILE_PNPM_VERSION`   | `latest`  | Corepack shim target                             |
| `IPILE_YARN_VERSION`   | `stable`  | Corepack shim target                             |
| `IPILE_RUST_TOOLCHAIN` | `stable`  | rustup channel                                   |

**Node tracks the latest LTS major, not the newest release.** Even
numbered majors only become LTS in the October after they ship, so for
half of every year "latest" and "latest LTS" are different answers. A
machine bootstrap is the wrong place to run a Current release.

**nvm is pinned by tag, never to a branch**, so a run months from now
installs what was tested rather than whatever `main` holds that day.

**pnpm, yarn and Rust have no hard pin**, and are declared anyway.
Corepack's shims are overridden per project by `packageManager`, and
`stable` is what a Rust toolchain is expected to track. Naming them keeps
the manifest a complete answer rather than half of one.

To change what a machine gets, edit `lib/manifest.sh`, run `pnpm dry` to
see the effect, then release. No module hardcodes a version.

## Git accounts

The problem: several git identities on one machine, and never having to
think about which one is active.

**The glue is the SSH host alias.** Each profile gets a named `Host`
block mapping an alias to the real host with its own key:

```
Host github-work
  HostName github.com
  User git
  IdentityFile ~/.ssh/id_ed25519_work
```

Clone through `gclone` and the alias is baked into that repository's
`.git/config`. Every future push uses the right key, with no switching.

```mermaid
sequenceDiagram
    autonumber
    actor You
    participant G as git
    participant H as Global pre-commit hook
    participant I as ~/.gitidentities
    participant S as ssh
    You->>G: gclone https://github.com/acme/api
    Note over G: origin is github-work:acme/api.git
    You->>G: git commit (first time in this repo)
    G->>H: Run hook
    H->>I: Look up github-work
    I-->>H: Name and email
    H->>G: Set local name, email and SSH signing key
    H->>H: Hand over to the repo's own pre-commit
    You->>G: git push
    G->>S: Connect to github-work
    S->>S: Host block picks id_ed25519_work
    Note over You,S: Pushed with the work key, signature verified via allowed_signers
```

### It reads before it writes

A profile lives in four independent places, and they drift:

| Source                 | Holds                                                |
| ---------------------- | ---------------------------------------------------- |
| `~/.gitidentities`     | One line per profile. Read by the hooks and helpers  |
| `~/.gitconfig-<alias>` | That profile's name, email, signing key              |
| `~/.ssh/config`        | The `Host` block, whose `IdentityFile` names the key |
| The keypair            | Wherever that `IdentityFile` points                  |

A profile's key is whatever its `Host` block's `IdentityFile` names, read
with `ssh -G` so `Include` and `Host *` resolve exactly as a real
connection does. Keys ipile generates are called `id_ed25519_<alias>`, but
a key you adopt keeps its own name.

`ipile git accounts` checks all four and prints a table, then every key in
`~/.ssh`, before asking for anything. It marks each profile complete or
names exactly what it is missing. The old version only looked at
`~/.gitconfig-*` and so could not see any of this.

### Seeing every key

```sh
ipile git keys          # read only
ipile git keys --test   # also logs in through each alias
```

```
  SSH keys in ~/.ssh

  ✓  ~/.ssh/id_ed25519  ed25519, me@personal.dev
     used by: github-personal   profile: github-personal   in agent: yes
  ✓  ~/.ssh/id_ed25519_work  ed25519, me@work.dev
     used by: github.com github-work   profile: github-work   in agent: yes
  ·  ~/.ssh/id_rsa  rsa, old laptop
     used by: nothing   profile: none   in agent: no

  Defaults  the key a plain git@<host> remote uses

     github.com     ~/.ssh/id_ed25519_work  explicit, github-work
```

Every key of any name or type, which `Host` blocks use it, which profile
it belongs to, and whether ssh-agent holds it. It also flags a `Host`
block pointing at a key that is not on disk. `--test` prints the account
each alias actually logs in as, and warns when two aliases reach the same
account, which means they share a key.

### The menu

After the tables, one action at a time, back to the menu after each:

```
  [1]  Add an account
  [2]  Rename a profile
  [3]  Change the default account
  [4]  Repair incomplete profiles (1)     only when one is
  [5]  Show profiles and keys again
  [6]  Done
```

A global git identity that predates ipile is offered as a profile first,
**with the key it already has**, so years of plain git do not end up
replaced by a new key nobody registered.

### Adding accounts

Existing profiles are never touched. Per account it collects alias, name,
host, username and email, confirms them, then:

1. **Offers the keys already in `~/.ssh` that no profile uses** before
   generating one. A key already on the account is worth more than a new
   one that is not. An adopted key keeps its name, or is renamed to
   `id_ed25519_<alias>` if you say so. If you say it is already on the
   account, the registration step is skipped and the connection test
   checks it instead. Otherwise it generates an ed25519 key, **optionally
   passphrase protected**
2. Appends an SSH config block with `IdentitiesOnly yes`, so ssh-agent
   cannot offer another account's key first
3. Registers the key with your host, **as both an authentication key and
   a signing key**. If the `gh` CLI is authenticated it offers to upload
   both for you instead of the copy and paste dance
4. Tests the connection, and **retries with you until it passes**:

```
  SSH test failed for github-work.

  [1] I have added the key now, test again
  [2] Show me the public key again
  [3] Show me the registration steps again
  [4] Regenerate the keypair and start this profile over
  [5] Continue without verifying, I will fix it later
```

5. Writes the profile config and the identity map line
6. Registers the key in `~/.ssh/allowed_signers`

That last step is why signing verifies. Signing and verifying are
separate settings: without an allowed signers file git signs correctly
and then reports "No signature", which reads as a signing failure. The old
`git-multiple-accounts.sh` never wrote it, so every multi account machine had
this bug.

### Renaming

Renaming moves everything together, because doing three of four is the
drift the scan exists to catch:

- The key file, if ipile generated it, and every `IdentityFile` naming it
- The `Host` line, matching the whole name so `github-work` never touches
  `github-workplace`
- `~/.gitconfig-<alias>` and its signing key path
- The `~/.gitidentities` line and the global signing key
- **Repositories under your projects folder** whose remotes use the old
  alias, or whose local signing key is the old path. They are listed and
  updated after you confirm. Without this every push from them fails with
  "Could not resolve hostname"

Renaming the key that plain `git@github.com` falls back to, such as
`~/.ssh/id_ed25519`, first pins it in a `Host github.com` block under its
new name, so those remotes keep working.

### Adding over an existing account

When a new account's name is already taken, ipile asks rather than
overwrites:

```
  [1] Keep it as it is, and add the new account under another name
  [2] Update it: new name, email or username, same key
  [3] Replace its key with a new one (the old key is backed up)
  [4] Skip this account
```

The first account added in a run also asks whether this run may update
existing accounts at all. "Add only" never touches them.

**Start fresh** is the third answer there: every account is backed up and
removed (its `~/.gitconfig-<alias>`, `Host` block, identity map line,
profiles file entry, the default block and the `includeIf` rules), so you
can add them again from nothing. SSH keys, other `Host` blocks and your
global identity are kept. It asks you to type `fresh`, and is never done
under `--yes`.

### Git settings

`git-globals` asks for a preset and an editor:

- **Recommended**: `git pull` rebases instead of making merge commits,
  `fixup!` commits autosquash, and status, log and fetch get faster
  (untracked cache, commit graphs)
- **Minimal**: exactly what ipile set before presets, so `git pull` keeps
  merging
- **Editor**: chosen from what is installed (`code --wait`, `nvim`, `vim`,
  `nano`), no longer always VS Code

Any setting your config repo's git config already sets is kept, and
listed as kept. New aliases: `git sync` (fetch, then rebase onto the
upstream), `git fixup <sha>`, `git amend`, `git pushf` (force with lease,
never a plain force), `git recent`, `git gone` and `git prune-gone`
(branches whose remote was deleted, removed one by one after asking),
`git last`, `git contributors`, `git root` and `git code`.

### Switching for now

`ipile git default` changes your default for good. `ipile git use` is for
"I am doing client work for the next hour":

```sh
ipile git use work      # both halves switch: commit identity and push key
ipile git use           # menu, marking the account in use and the default
ipile git use --back    # back to your default
```

The default stays recorded, so `ipile git sync` does not switch you back
while you are on another account, and `ipile doctor` mentions that you are.
Choosing a new default with `ipile git default` ends the switch.

### One file for every account

Every account is written down once, in `~/.config/ipile/profiles`, in
git's own config format:

```ini
[profile "work"]
    name = Me Work
    email = me@work.dev
    host = github.com
    username = mework
    key = ~/.ssh/id_ed25519_work
    folder = ~/Projects/work
[default]
    profile = work
```

`ipile git sync` writes everything else from it: `~/.gitidentities`,
`~/.gitconfig-<alias>`, each `Host` block's `IdentityFile`,
`allowed_signers`, the default block and the `includeIf` rules. It writes
only what differs, so running it twice changes nothing. Every change made
from the menu updates the file and the generated files together, and
`ipile doctor` lists anything that has drifted from it.

A machine set up before the file existed is shown the file it would get,
and asked, the first time `ipile git accounts` or `ipile git sync` runs.
Declining keeps everything working as before.

### Identity by remote and by folder

Each account also gets `includeIf` rules in your global git config, so
the right identity applies **without any hook**, even in a repository
cloned with plain `git clone` or one where husky has replaced the hooks:

```ini
[includeIf "hasconfig:remote.*.url:github-work:*/**"]
    path = ~/.gitconfig-work
[includeIf "gitdir:~/Projects/work/"]
    path = ~/.gitconfig-work
```

- **By remote** (git 2.36 or newer): any repository whose remote goes
  through `github-work` commits as work. Written for every account
- **By folder**: "Use an account for everything in a folder" in the menu.
  Every repository under that folder commits as that account

The rules go into the file git really uses as the global config, which is
`~/.config/git/config` on a machine without `~/.gitconfig`. ipile never
creates `~/.gitconfig` there, since that would change where every later
`git config --global` writes. The rules stay below any `[user]` section,
because in git config the last value wins.

### Moving to a new machine

```sh
ipile export work-accounts.ini   # on the old machine
ipile import work-accounts.ini   # on the new one
```

The export is the profiles file plus each key's fingerprint, and never a
private key. Import recreates the accounts. For each key that is not on
the new machine it offers to generate one, register it (through `gh` when
signed in) and test the connection, then runs sync.

### Checking keys against GitHub

`ipile git keys --test` and `ipile doctor --network` also ask GitHub,
through `gh`, whether each key is on the right account **as an
authentication key and as a signing key**. That catches what `ssh -T`
cannot: a key that pushes fine but leaves commits unverified, or a key
added to the wrong one of your accounts. Each profile is checked as the
`gh` login with its username, so several accounts work. Checking signing
keys needs one extra scope, and ipile prints the command when it is
missing:

```sh
gh auth refresh -h github.com -s read:ssh_signing_key
```

### The default account

Two things decide the default, and changing only one commits as one
account while pushing as another:

| Half                                  | Decides                         |
| ------------------------------------- | ------------------------------- |
| Global `user.name`, `user.email`, key | Who commits say they are from   |
| The key for plain `git@github.com`    | Which account receives the push |

`ipile git default` sets both:

```sh
ipile git default             # menu
ipile git default work        # directly, either spelling: work or github-work
ipile git default --dry-run   # show what would change
```

The push half is a block ipile owns at the top of `~/.ssh/config`, fenced
by markers so switching replaces it rather than adding another:

```
# >>> ipile default github.com >>>
Host github.com
  HostName github.com
  User git
  IdentityFile ~/.ssh/id_ed25519_work
  IdentitiesOnly yes
# <<< ipile default github.com <<<
```

A `Host github.com` block of your own is never edited. ipile's goes above
it, so its key is tried first. `ipile doctor` flags the two halves
disagreeing.

### What the prompts accept

Every field is checked as you type it, so a typo is caught at the prompt
rather than three steps later in a failing `ssh -T`.

| Field        | Accepted                                                             | Rejected                                                                      |
| ------------ | -------------------------------------------------------------------- | ----------------------------------------------------------------------------- |
| **Name**     | Any text                                                             | Empty, or containing `\|`, which is the field separator in `~/.gitidentities` |
| **Email**    | Any address with a real domain, `you@work.co.uk` as readily as gmail | `email`, `foo@bar`, anything with a space                                     |
| **Host**     | A bare hostname, `github.com` or `git.internal.dev`                  | Schemes, paths, ports, `https://github.com`                                   |
| **Username** | A handle, **or a pasted profile URL**                                | Anything that is not a valid handle once the URL is stripped                  |
| **Alias**    | Lowercase letters, digits, `.`, `-`, `_`                             | Uppercase or leading punctuation, since it becomes a filename                 |

**Paste the URL if that is what you have.** All of these store
`musathedev`:

```
musathedev
github.com/musathedev
www.github.com/musathedev
https://github.com/musathedev
https://www.github.com/musathedev/
git@github.com:musathedev
```

**An unrecognised host is questioned, not assumed.** The four hosts ipile
knows are `github.com`, `gitlab.com`, `bitbucket.org` and `codeberg.org`.
Type something close to one and it offers the correction:

```
  ⚠  gitbub is not a host I recognise.
     Did you mean github.com? (Y/n)
```

Decline, and it asks whether you really meant it, defaulting to **no**:

```
  ⚠  gitbub is not one of the hosts I know.
  →   github.com gitlab.com bitbucket.org codeberg.org
     Is that really your origin host? (y/N)
```

Nothing is ever silently corrected. A self hosted forge is a legitimate
answer, so the confirm exists to let you say yes, not to talk you out of
it.

Finally, the four values are shown back before anything is written:

```
  → Name      Olorunshogo Musa
  → Email     you@example.com
  → Host      github.com
  → Username  musathedev

  Is that right? (Y/n)
```

### Non GitHub hosts

Each profile has a host field, defaulting to `github.com`. GitLab,
Bitbucket, Gitea and self hosted instances work. The alias prefix follows
the host, so `github-work` and `gitlab-work` can coexist.

Only the four hosts above are _recognised_ by name; any other valid
hostname is accepted once you confirm it. Recognition drives the typo
suggestion, nothing else.

### Several accounts in one repository

This is the part other tools do not do. A repository can push to more
than one account, because the account is chosen by the SSH host alias
baked into each remote's URL. `gremote` does that rewriting for you.

```sh
gclone https://github.com/acme/api          # origin, cloned as work
gremote add fork https://github.com/me/api  # a second remote, as personal
gremote list                                # who pushes what
```

```
  Remotes

  origin       github-work:acme/api.git
               Work User <work@example.com>

  fork         github-personal:me/api.git
               Personal User <personal@example.com>

  Committing as: Work User <work@example.com>
```

Each remote authenticates with its own key. Pushing to `origin` uses the
work key, pushing to `fork` uses the personal one, and neither asks you
anything.

**One thing to understand, because it surprises everyone.** Git stamps
the author into a commit when the commit is made, not when it is pushed,
and a repository has one identity at a time. So several remotes decide
**which key authenticates each push**, not **who authored the commits**.
The last line of `gremote list` is there to say which identity is
actually doing the committing.

That is also why `pre-push` warns rather than fixes:

```
  →  Pushing to fork as: Work User <work@example.com>

  !  These commits were not authored by fork's identity.
     Expected: personal@example.com
     Found:    work@example.com
     The author is set when a commit is made, so this is not fixed by
     pushing elsewhere. To change it: gitprofile use <alias>, then rebase.
```

It fires at the last moment a rebase is still cheap, which is before the
commits leave your machine. It does not block the push, because whether
the author is wrong is your call and not the tool's.

### Everyday use

```sh
gclone https://github.com/acme/api   # clone as a chosen identity
gremote add fork <url>               # add a remote on another account
gremote list                         # remotes, identities, and the committer
git whoami                           # who does this repo commit as
gitprofile                           # list profiles, active one marked
gitprofile work                      # override for this shell only
gitprofile use github-work           # set THIS repo's identity, permanently
$EDITOR ~/.config/ipile/profiles     # edit by hand, then: ipile git sync
```

`gitprofile work` and `gitprofile use work` are different on purpose. The
first exports into the current shell, lasting until you close it and
reaching every repository you touch from it. The second writes to this
repository's config, surviving new shells and affecting nothing else.

## Safety

| Guarantee                           | How                                                                                        |
| ----------------------------------- | ------------------------------------------------------------------------------------------ |
| **Nothing is overwritten unbacked** | Every write backs the file up to `~/.ipile/var/backups/<run-id>/` first, with a `MANIFEST` |
| **Reversible**                      | `ipile restore <run-id>` puts them all back                                                |
| **Previewable**                     | `--dry-run` prints every change and makes none                                             |
| **Idempotent**                      | Running twice adds no duplicate config, aliases or shell functions                         |
| **Auditable**                       | Every run writes a transcript to `~/.ipile/var/logs/`                                      |
| **Verified downloads**              | Install and update both check SHA256 before unpacking                                      |

### Commands you are asked to run

ipile's own installer is the only command its docs ask you to pipe into a
shell, and it is checksum verified. Be wary of anything else that arrives
as a "verification" or "take-home" step, especially from a recruiter.
[A real example, taken apart](docs/security/fake-recruiter-beacon.md):
a one-line `curl` that identified its target to a stranger's server and
hid itself while doing it. The repositories such campaigns send next are
what `ipile guard` scans for.

### Hooks do not break your other hooks

`core.hooksPath` is global: once set, git stops looking in `.git/hooks`
entirely. The old scripts installed a `pre-commit` that chained to the repo's own hook
but a `pre-push` that did not, and installed no other hook types at all,
which silently disabled husky, lefthook and commitlint machine wide.

ipile installs **sixteen** hook types, every client-side hook a developer
machine can fire except two, and each one hands over to the repository's
own hook of the same name, passing arguments and stdin through and
propagating the exit code. `ipile doctor` checks that the chaining is
intact.

```
pre-commit          prepare-commit-msg   commit-msg        post-commit
pre-push            pre-rebase           post-rewrite      pre-merge-commit
post-merge          post-checkout        pre-auto-gc       push-to-checkout
applypatch-msg      pre-applypatch       post-applypatch   sendemail-validate
```

`post-rewrite` and `pre-merge-commit` matter more than they look: husky
and lefthook both use them, so a machine missing them runs your amend and
merge hooks nowhere.

**Two are left out on purpose, and the reason was measured.**
`reference-transaction` fired **202 times during one fetch of 100 refs**,
and twice per commit; `post-index-change` fires on every index write.
Chaining either would add roughly 750ms to a fetch that otherwise takes
37ms, permanently, for a hook almost nobody defines. If you need one,
unset `core.hooksPath` in that repository. The server-side hooks
(`pre-receive`, `update`, `post-receive`, `post-update`, `proc-receive`)
never run on a developer's machine, and `fsmonitor-watchman` is selected
by `core.fsmonitor` rather than found in the hooks directory.

## Architecture

One dispatcher, a core that every module shares, and modules that know
nothing about each other.

```mermaid
flowchart TD
    CLI["bin/ipile<br/>the dispatcher"] --> CMD["menu · run · one module<br/>status · doctor · restore"]
    CMD --> REG["lib/core/registry.sh<br/>resolves MODULE_NEEDS, orders, prompts, runs"]
    REG --> MOD["lib/modules/*.sh<br/>describe · detect · apply · verify"]
    MOD --> CORE
    MOD --> MAN["lib/manifest.sh<br/>every pinned version"]
    MOD --> AS["lib/assets/<br/>configs, hooks, shell helpers"]
    subgraph CORE["lib/core"]
        UI["ui.sh<br/>prompts and output"]
        VAL["validate.sh<br/>pure predicates"]
        OS["os.sh<br/>OS and package manager"]
        FS["fs.sh<br/>writes, backups, dry run"]
        ST["state.sh<br/>what a run did"]
        ID["identity.sh<br/>git profile sources"]
        PJ["projects.sh<br/>where projects live"]
    end
    FS --> HOME[(Your home directory)]
    ST --> VAR[("var/<br/>run logs and backups")]
```

Four properties fall out of that shape:

- **`--dry-run` cannot be forgotten.** No module writes directly. They
  all go through `fs.sh`, so a new module inherits dry run and backups
  without doing anything.
- **`doctor` cannot drift from the installer**, because it calls the same
  `verify()`.
- **A module is addable without touching anything else.** Drop a file in
  `lib/modules/`, add its id to the list, and the menu, `status`,
  `doctor`, `--only` and `--skip` all pick it up.
- **Validation is testable on its own**, because `validate.sh` holds
  predicates that print nothing and read nothing. Prompting, retrying and
  every message live in `ui.sh`.

## Repository layout

**Stack:** bash 3.2 · POSIX sh installer · shellcheck · shfmt · Prettier · husky · lint-staged · GitHub Actions

```
ipile/
├── bin/
│   └── ipile                  The dispatcher, and the only entry point
├── lib/
│   ├── core/
│   │   ├── ui.sh              Colours, banner, prompts, every output helper
│   │   ├── validate.sh        Field predicates and forge recognition
│   │   ├── os.sh              OS and package manager detection
│   │   ├── fs.sh              Writes, backups, and the --dry-run wrapper
│   │   ├── state.sh           What a run did, read by status and update
│   │   ├── identity.sh        The four sources a git profile lives in
│   │   ├── projects.sh        Where your projects live, asked once, shared
│   │   └── registry.sh        Module ordering and MODULE_NEEDS resolution
│   ├── modules/               Seventeen modules, one contract
│   ├── assets/                Config files, hooks, shell helpers, and the
│   │                          standalone dev-guard, dev-cleanup and
│   │                          upgrade-ubuntu binaries
│   ├── manifest.sh            Every pinned version, in one place
│   ├── doctor.sh              Verify everything, change nothing
│   └── update.sh              Self update, checksum verified
├── .github/
│   └── workflows/release.yml  Builds and publishes a release on a v* tag
├── scripts/
│   ├── shellcheck.sh          Lint, fetching a static binary if needed
│   └── shfmt.sh               Format, fetching a static binary if needed
├── docs/
│   ├── assets/                Logo, light and dark
│   └── CONTEXT.md             Conventions, safety rules, why ipile is shaped so
├── installer.sh               What the curl one liner runs
├── build-and-install.sh       Packs the tarball and writes SHA256SUMS
├── version.txt                The published version, polled by update
├── package.json               Script runner for local work
└── LICENSE                    MIT
```

Nothing shipped is generated from a heredoc. What you read in this
repository is what runs on the machine.

## Local development

ipile needs no Node to run. `package.json` exists only so the commands
you use while working on it have names.

```sh
git clone git@github.com:Zunetra/ipile.git
cd ipile
pnpm lint:install     # fetches a shellcheck binary into .tools/
pnpm test
```

### Trying it without touching your machine

Two levels. The first shows you the plan, the second shows you the
result.

```sh
pnpm dry              # the plan against your real machine, writes nothing
pnpm dry:yes          # same, no prompts
```

A dry run leads with the same module status table `ipile status` prints,
so you see what is already in place before the plan for the rest.

```sh
pnpm demo             # the full interactive flow, into /tmp/ipile-demo
pnpm demo:accounts    # just the git accounts flow, which is the one to watch
pnpm demo:doctor      # doctor against the sandbox
pnpm demo:tree        # what the sandbox produced
pnpm demo:clean       # delete it
```

`demo` sets `HOME=/tmp/ipile-demo`, so everything runs for real, writes
real files, and none of them are yours. It is the honest way to see the
flow, because a dry run can only tell you it _would_ generate a key,
while the sandbox gives you the key, the `~/.ssh/config` block, and the
retry menu when the connection test fails.

Two things to expect in the sandbox: the SSH test genuinely reaches
GitHub and will fail for a key you have not registered, which is the
point, and state still lands in `ipile/var/` next to the checkout rather
than in the fake home.

### Every script

| Script               | What it runs                                |
| -------------------- | ------------------------------------------- |
| `pnpm start`         | `ipile` from the checkout, interactive menu |
| `pnpm run help`      | `ipile help`, the command reference         |
| `pnpm status`        | `ipile status`                              |
| `pnpm doctor`        | `ipile doctor`                              |
| `pnpm dry`           | `ipile run --dry-run`                       |
| `pnpm dry:yes`       | `ipile run --dry-run --yes`                 |
| `pnpm demo`          | Full flow into `/tmp/ipile-demo`            |
| `pnpm demo:accounts` | The `git-accounts` module into the sandbox  |
| `pnpm demo:doctor`   | `doctor` against the sandbox                |
| `pnpm demo:tree`     | List what the sandbox produced              |
| `pnpm demo:clean`    | Delete the sandbox                          |
| `pnpm check`         | `bash -n` across `bin/` and `lib/`          |
| `pnpm lint`          | shellcheck, with the vetted exclusions      |
| `pnpm lint:install`  | Fetch the shellcheck binary only            |
| `pnpm build`         | Pack the tarball and write `SHA256SUMS`     |
| `pnpm test`          | `check`, then `lint`                        |

`pnpm lint` prefers a `shellcheck` already on your `PATH` and otherwise
downloads a static binary into `.tools/`, detecting linux or darwin and
x86_64 or aarch64. It **fails** when it cannot lint, unlike
`build-and-install.sh`, which prints a skip notice and carries on.

## Build and release

The release workflow also builds `ipile_<version>_all.deb`
(`packaging/build-deb.sh`) and, when a `HOMEBREW_TAP_TOKEN` secret exists,
renders `packaging/homebrew/ipile.rb.tmpl` into `Zunetra/homebrew-tap`.
Without the secret that step says so and skips, so a release never fails
for want of the tap.

Other workflows: `ci.yml` (every push and PR, Ubuntu and macOS), `wsl.yml`
(Ubuntu inside WSL on Windows: main, weekly, on demand) and `demo.yml`
(re-records `docs/demo/demo.gif`, on demand).

```sh
pnpm build            # or: bash build-and-install.sh
```

It syntax checks every script, runs shellcheck if available, packs
`lib/` and `bin/` into `ipile.tar.gz`, and writes `SHA256SUMS`. A syntax
error aborts the build, because a tarball that ships one installs
cleanly and then breaks on someone else's machine.

The version comes from `version.txt`, and the same string is packed as
`VERSION`, so the two cannot drift. Keep
`package.json`'s `version` in step with it by hand; nothing enforces
that yet.

Releasing:

1. Edit the scripts, and `lib/manifest.sh` if a pinned version moved
2. Bump `version.txt`
3. Push a tag matching `v*` that equals `version.txt`, for example
   `v1.0.1`. The workflow fails if they differ
4. `.github/workflows/release.yml` builds the artifact with
   `IPILE_BASE_URL` set to the GitHub Releases download URL, then uploads
   `ipile.tar.gz`, `SHA256SUMS`, `version.txt` and `installer.sh` to the
   release

The workflow exists so the URL embedded in `bin/ipile` and `lib/update.sh`
matches where the assets are uploaded. To build locally, run
`pnpm build`. `IPILE_BASE_URL` defaults to the same GitHub Releases URL;
set it only to build for a mirror.

`SHA256SUMS` is not optional. `update.sh` refuses to install an
unverified download.

Override the host with `IPILE_BASE_URL=... pnpm build`.

### Planned, not built

Recorded here rather than implied. See
[handbook 0004](https://github.com/Zunetra/handbook/blob/main/decisions/0004-distribution-channels.md).

- **npm, Homebrew and crates.io.** Only the shell installer exists. The
  crates.io channel needs a thin Rust wrapper, because crates.io will not
  host a bash project and rewriting a machine bootstrap in Rust would
  need a toolchain the machine does not have yet.
- **A published release.** The workflow is in place. Until a `v*` tag has
  been pushed and its assets exist, the install URL above returns nothing.
  Confirm a release exists before relying on it.
- **`ipile uninstall --revert`.** `ipile restore` covers files. Nothing
  yet reverses git config keys.

## Troubleshooting

Start with:

```sh
ipile doctor           # what is wrong, changes nothing
ipile doctor --fix     # offers a fix for each problem, then checks again
```

`--fix` asks before each fix, and `--fix --dry-run` shows what it would
do. Each fix is the ipile command that already handles that case, such as
`ipile git sync` for drift or `ipile git default` for mismatched
accounts, so doctor carries no repair logic of its own.
`--network` adds the connection tests and the GitHub key checks.

### `ipile: command not found` right after installing

A running shell does not re-read its rc file. `source ~/.bashrc`, or
restart the terminal. `ipile doctor` checks whether `~/.local/bin` is
actually on your `PATH`.

### `The term 'IPILE_FORCE_INSTALL=1' is not recognized` on Windows

That is PowerShell reading a shell command. ipile does not run in
PowerShell or Git Bash: install WSL and run the command inside the
Ubuntu terminal (see [Install](#install)). Git Bash, MSYS2 and Cygwin
get the same message from the installer itself.

### Commits show as unverified on GitHub

The key is on the account as an authentication key but not as a signing
key. `ipile git keys --test` says so for each account. Add the same public
key again at <https://github.com/settings/keys> with type **Signing Key**.

### Commits show one account but pushes land on another

The global identity and the key plain `git@github.com` uses belong to
different profiles. `ipile doctor` names both. Fix with
`ipile git default`, which sets them together.

### `No such file or directory` for `~/.local/lib/...`

v1.0.0 resolved its install directory from the `~/.local/bin` symlink
instead of the file it points to, so every command failed. `ipile update`
is broken by the same bug, so reinstall once with
`IPILE_FORCE_INSTALL=1` (see [Install](#install)). Fixed in v1.0.1.

### Commits are signed but show unverified

The key has to be on your host **twice**, once as an Authentication Key
and once as a Signing Key. `ipile git accounts` walks you through both
and retries until the connection test passes.

### `git log --show-signature` says "No signature"

Missing or incomplete `~/.ssh/allowed_signers`. `ipile doctor` checks for
this specifically, including whether your own email is listed. Fix with
`ipile git identity`.

### A repository's own hooks stopped running

They should not. Run `ipile doctor`, which verifies every installed hook
chains to the repository's own. If one reports "does NOT chain", re-run
`ipile git-hooks`.

### I want my old config files back

```sh
ipile restore              # list runs
ipile restore 20260814-212711
```

### The connection test keeps failing

It loops rather than giving up, offering to show the key again, show the
steps again, or regenerate the keypair. Outside the tool:

```sh
ssh -T git@github-work     # per alias
ipile doctor --network     # tests every profile
```

### Output is full of escape codes

You are piping to something that is not a terminal but forcing colour
somewhere upstream. Set `NO_COLOR=1`. Colour is dropped automatically
when stdout is not a terminal.

## Migrating from dev-setup.sh

Run the installer again. Nothing is migrated automatically because
nothing needs to be: your git config, SSH keys, hooks and home directory
config files are all where the old scripts left them, and ipile detects
them.

```sh
curl -fsSL https://github.com/Zunetra/ipile/releases/latest/download/installer.sh | sh
ipile status     # see what ipile thinks is already done
ipile doctor     # see what the old scripts left broken
```

`ipile doctor` will most likely flag two things the old scripts left behind:

- **No `allowed_signers`**, if you used `git-multiple-accounts`. Fix with
  `ipile git identity`.
- **Hooks that do not chain**, if you used the old hook system. Fix with
  `ipile git-hooks`.

The old command names still work and forward to the new ones:

| Old                           | New                  |
| ----------------------------- | -------------------- |
| `ipile dev-setup`             | `ipile run`          |
| `ipile git-multiple-accounts` | `ipile git accounts` |

The two old scripts, `dev-setup.sh` and `git-multiple-accounts.sh`, are
gone. They duplicated seven config files between them and had already
drifted apart. That duplication is what ipile exists to remove.

## Privacy

ipile sends nothing anywhere. No telemetry, no analytics, no update
pings beyond fetching `version.txt` from the release page to tell you a new
version exists. A tool that handles SSH keys has no business phoning home.

What we do look at: download counts on the release page
(`scripts/stats.sh`), and the issues you choose to open. If you have thirty
seconds, [tell us which modules you use](https://github.com/Zunetra/ipile/issues/new?template=modules.yml).
ipile shows that link once, after your first run, and never again.

## Contributing

Read [docs/CONTEXT.md](docs/CONTEXT.md) first. It holds the module
contract, the safety rules, and the bugs that are not to be
reintroduced. The short version:

- **Keep every module skippable.** The prompt in front of each one is the
  contract, and it is why the tool is safe to re-run.
- **Never write outside `run`, `fs_write` or `fs_install_asset`.** They
  are what make `--dry-run` and the backups work. A direct `cat >` or
  bare `git config` bypasses both.
- **`detect()` must not write anything**, caches included. `rustup
component list` creating `~/.rustup` was a real dry run violation.
- **Never overwrite user data without asking.** Existing keys are reused,
  appends are grep guarded, regeneration defaults to no.
- **Config content lives in `lib/assets/`, never in a heredoc.** Two
  modules installing the same file must install the same bytes.
- **bash 3.2 safe.** No `${VAR,,}`, no associative arrays, no `mapfile`,
  no namerefs.
- **`sed -i` is not portable.** Use `fs_sed_inplace`.
- **A helper assigning through `eval` must namespace its own locals**, or
  it silently writes its own variable instead of the caller's.
- Bash section dividers are `# === Section Name`.
- **No em dash** in any script, comment, commit message or document.
- Commit messages are one line, `<type>: <description>`.

Before opening a pull request:

```sh
pnpm test        # bash -n, then shellcheck at zero findings
pnpm demo        # exercise the flow you changed, in the sandbox
```

## Organisation

ipile is a [Zunetra](https://github.com/Zunetra/handbook) project. Org level decisions, including
naming, distribution channels and the README standard, live in that
repository. The sibling projects are [culm](https://github.com/Zunetra/culm), the workspace
scaffolder and task runner, and [Klassivox](https://github.com/Zunetra/Klassivox), the school
management platform.

## Licence

MIT. See [LICENSE](LICENSE).
