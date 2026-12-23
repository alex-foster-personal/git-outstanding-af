# git-outstanding-af

Finds git work that exists in only one place: uncommitted changes, stashes, and commits that are on no remote, across many repositories and, over ssh, many machines. It is for anyone who works in more clones, worktrees or computers than they can remember, and wants to know what a dead disk would take with it.

Started Thu 6 Aug 2026 as a private tool. This public copy was cleaned up and published, with a fresh history, on Wed 23 Dec 2026.

![A scan of three sample repositories finds an uncommitted change, two commits on no remote and a stash; after the branch is pushed, a second scan no longer lists it.](docs/demo.svg)

It only reports. It does not commit, push, fetch or clean up anything.

## Requirements

- bash 3.2 or later (the one that ships with macOS is enough)
- git 2.15 or later
- macOS or Linux
- for other machines: `ssh` that logs in without a password prompt, and bash and git on the far side

## Install

```bash
git clone https://github.com/alex-foster-personal/git-outstanding-af.git
cd git-outstanding-af
mkdir -p ~/.local/bin
ln -s "$PWD/git-outstanding-af" ~/.local/bin/git-outstanding-af
```

With `~/.local/bin` on your `PATH`, git also finds it as `git outstanding-af`. The link needs `scan.sh` to stay in the cloned folder.

## Use

Search folders on this machine:

```bash
git-outstanding-af /srv/code /srv/work
```

```text
== local  1 uncommitted, 1 unpushed, 1 with stashes

  UNCOMMITTED (in no commit, lost if the disk dies)
    /srv/code/website                                  main                         staged=0 unstaged=1 untracked=1

  UNPUSHED (committed, on no remote)
    /srv/code/parser                                   new-lexer                    2 commit(s) on no remote (no upstream)

  STASHED (stashes are never pushed)
    /srv/code/parser                                   -                            1 stash(es)

  3 at-risk finding(s). Nothing is fixed automatically, committing and pushing is your call.
```

It searches only the folders you name. With no folders and no config file it stops with an error; it never decides to search your home folder.

### Several machines

Put machines and folders in `~/.config/git-outstanding-af/config`, or `$XDG_CONFIG_HOME/git-outstanding-af/config` if that variable is set (see [config.example](config.example)):

```text
local              ~/code
laptop             ~/code
build.example.com  /srv/repos
```

Each line is a machine and one folder. `local` is this machine; anything else is passed to `ssh`, so a host alias from `~/.ssh/config` works. Folders start with `/` or `~`, and may contain spaces.

```bash
git-outstanding-af                      # every machine in the config
git-outstanding-af --host laptop        # just one (repeatable)
git-outstanding-af --config other.conf  # another file
```

`GIT_OUTSTANDING_AF_CONFIG` also names a config file. If you give folders on the command line, the config file is not read.

### Scripts and cron

```bash
git-outstanding-af --tsv /srv/code
```

```text
local	DIRTY	/srv/code/website	main	staged=0 unstaged=1 untracked=1
local	STASH	/srv/code/parser	-	1 stash(es)
local	NOPUSH	/srv/code/parser	new-lexer	2 commit(s) on no remote (no upstream)
```

The columns are machine, kind, repository, branch and detail. Kinds are `DIRTY`, `NOPUSH`, `STASH`, `AHEAD` and `ERROR`.

| Exit status | Meaning |
| :--- | :--- |
| 0 | Everything found is committed and pushed |
| 1 | Something is not |
| 2 | Wrong usage, or nothing was found but something could not be checked (a machine unreachable, a folder missing, a repository git cannot read) |

If there are findings and also something that could not be checked, the status is 1 and the problems are listed.

## What it reports

A branch is a pointer, so it is never itself "uncommitted". What can be lost is different in each case, and so is the fix:

| Kind | Means | Fix |
| :--- | :--- | :--- |
| `DIRTY` | Changes in a working tree, including untracked files, that are in no commit. Gone if the disk dies. | commit them |
| `NOPUSH` | Commits that are on no remote: a branch never pushed, a branch ahead of its upstream, or a detached HEAD. Gone if the disk dies. | `git push` |
| `STASH` | Stashed changes. They are never pushed. | apply and commit, or drop |
| `AHEAD` | A branch ahead of its upstream whose commits are all on some other remote branch. Information only, not counted in the exit status. | nothing urgent |

"Ahead of upstream" is not the same as "at risk". A branch can be ahead of `origin/<itself>` while every one of its commits has already been pushed somewhere else. So every branch gets the same test, with or without an upstream: how many of its commits are on no remote (`git rev-list --count <branch> --not --remotes`)?

## How it works

`scan.sh` looks for `.git` folders and files under each folder, skipping dependency and build folders such as `node_modules`, `target` and `venv` unless one is itself a repository. It asks git about each one. Branches and stashes are shared by linked worktrees, so they are reported once per repository; uncommitted changes are reported for each worktree.

For other machines, `git-outstanding-af` pipes `scan.sh` into `bash -s` on the far side, over ssh. Nothing is installed there. The scan ends with a marker line, and a scan that does not reach it is reported as unfinished instead of clean.

If a machine needs a different command to start bash, set it in the config:

```text
winbox        /c/code
shell winbox  "C:\Program Files\Git\bin\bash.exe" -s
```

## Test

```bash
bash tests/run-tests.sh
```

It builds repositories with local bare remotes in a temporary folder, and uses a stand-in `ssh`, so it needs no network. CI runs it on Ubuntu and on macOS with bash 3.2.

## Uninstall

```bash
rm ~/.local/bin/git-outstanding-af
rm -r ~/.config/git-outstanding-af   # if you made a config
```

Then delete the cloned folder.

## Known gaps

- "On a remote" means "in a remote-tracking branch on disk". Nothing is fetched, so if a branch was deleted or rewritten on the server, you are not told until you run `git fetch --prune`.
- A remote that is another folder on the same disk counts as a remote.
- Not reported: ignored files (such as `.env`), commits reachable only from tags or other refs outside `refs/heads`, commits left only in the reflog, and changes hidden with `assume-unchanged` or `skip-worktree`.
- Bare repositories are not searched, and symlinks inside a searched folder are not followed.
- If a folder you name is inside a repository and has other repositories below it, only those below are checked, and you are not told about the outer one.
- In a partial clone, older git (roughly before 2.45) may ignore `GIT_NO_LAZY_FETCH` and download missing objects during a scan.
- A linked worktree outside the searched folders has its branches checked, but not its uncommitted changes or a detached HEAD.
- Windows with Git for Windows as the remote machine (the `shell` line above) has not been tested in this repository.
- Machines are scanned one after another. There is a 10 second limit on connecting, and none on the scan itself.
- Paths containing a tab or a newline will break the output.

## Licence

Apache-2.0, see [LICENSE](LICENSE). Copyright 2026 Alex Foster.
