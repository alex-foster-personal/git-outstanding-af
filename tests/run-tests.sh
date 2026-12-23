#!/usr/bin/env bash
#
# Builds throwaway repositories with local bare remotes in a temporary folder and
# checks what git-outstanding-af says about them. No network, no real ssh: a
# stand-in "ssh" on PATH runs the remote command on this machine.
#
# Usage: bash tests/run-tests.sh   (it tests with the same bash that runs it)
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOL="$ROOT/git-outstanding-af"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/goaf-test.XXXXXX") || exit 1
TMP=$(cd "$TMP" && pwd -P)
trap 'rm -rf "$TMP"' EXIT

# Keep the tests away from your own git settings and config file.
export HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/home/.config" GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME="Example Person" GIT_AUTHOR_EMAIL="person@example.com"
export GIT_COMMITTER_NAME="Example Person" GIT_COMMITTER_EMAIL="person@example.com"
unset GIT_OUTSTANDING_AF_CONFIG GIT_CONFIG_GLOBAL GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE CDPATH
mkdir -p "$HOME"

PASSED=0
REMOTES=0
FAILED=0
OUT=''
RC=0
TAB=$'\t'

run() { OUT=$("$BASH" "$TOOL" "$@" 2>&1); RC=$?; }

ok()   { PASSED=$((PASSED + 1)); printf 'ok    %s\n' "$1"; }
fail() { FAILED=$((FAILED + 1)); printf 'FAIL  %s\n      rc=%s output:\n%s\n' "$1" "$RC" "$OUT"; }

rc_is()  { if [ "$RC" -eq "$2" ]; then ok "$1"; else fail "$1"; fi; }
has()    { case "$OUT" in *"$2"*) ok "$1" ;; *) fail "$1" ;; esac; }
hasnt()  { case "$OUT" in *"$2"*) fail "$1" ;; *) ok "$1" ;; esac; }
# Number of TSV rows of one kind.
rows_is() {
  local n
  n=$(printf '%s\n' "$OUT" | awk -F'\t' -v k="$2" '$2==k {n++} END {print n+0}')
  if [ "$n" -eq "$3" ]; then ok "$1"; else fail "$1 (found $n)"; fi
}

q() { git "$@" >/dev/null 2>&1 || { echo "setup failed: git $*" >&2; exit 1; }; }

# new_repo DIR: a clone of its own bare remote, one commit, pushed.
new_repo() {
  local dir="$1" bare
  REMOTES=$((REMOTES + 1))
  bare="$TMP/remotes/$REMOTES.git"
  q init --bare "$bare"
  q init "$dir"
  q -C "$dir" symbolic-ref HEAD refs/heads/main
  q -C "$dir" remote add origin "$bare"
  commit "$dir" file.txt
  q -C "$dir" push -u origin main
}

commit() {
  echo "change $RANDOM" >>"$1/$2"
  q -C "$1" add "$2"
  q -C "$1" commit -m "change $2"
}

#----------------------------------------------------------------------
echo "# clean"
C="$TMP/clean"
new_repo "$C/tidy"
run "$C"
rc_is "clean tree exits 0" 0
has   "clean tree says so" "Everything is committed and pushed."
has   "clean tree counts what it checked" "clean (1 working tree(s))"
run --tsv "$C"
if [ -z "$OUT" ]; then ok "clean --tsv is empty"; else fail "clean --tsv is empty"; fi

echo "# dirty and untracked"
D="$TMP/dirty"
new_repo "$D/edited"
echo more >>"$D/edited/file.txt"
new_repo "$D/added"
echo new >"$D/added/notes.txt"
git -C "$D/added" config status.showUntrackedFiles no
run --tsv "$D"
rc_is   "dirty exits 1" 1
rows_is "two dirty rows" DIRTY 2
has     "unstaged change" "local${TAB}DIRTY${TAB}$D/edited${TAB}main${TAB}staged=0 unstaged=1 untracked=0"
has     "untracked file, even when git hides them" "$D/added${TAB}main${TAB}staged=0 unstaged=0 untracked=1"
q -C "$D/added" add -N notes.txt
run --tsv "$D"
has     "a file added with -N is counted" "$D/added${TAB}main${TAB}staged=0 unstaged=1 untracked=0"

echo "# unpushed branch without upstream"
U="$TMP/noupstream"
new_repo "$U/repo"
q -C "$U/repo" checkout -b feature
commit "$U/repo" feature.txt
q -C "$U/repo" checkout main
q -C "$U/repo" branch merged-already
run --tsv "$U"
rc_is   "unpushed exits 1" 1
rows_is "only the branch with unique commits" NOPUSH 1
has     "names the branch" "feature${TAB}1 commit(s) on no remote (no upstream)"

echo "# ahead of upstream, on no remote"
A="$TMP/ahead"
new_repo "$A/repo"
commit "$A/repo" file.txt
commit "$A/repo" file.txt
run --tsv "$A"
has "counts the unpushed commits" "main${TAB}2 commit(s) on no remote (ahead 2 of origin/main)"

echo "# ahead of upstream, already on another remote branch"
E="$TMP/elsewhere"
new_repo "$E/repo"
commit "$E/repo" file.txt
q -C "$E/repo" push origin main:backup
run --tsv "$E"
rc_is   "ahead alone exits 0" 0
rows_is "reported as AHEAD" AHEAD 1
rows_is "not as NOPUSH" NOPUSH 0
run "$E"
has "summary says not counted" "1 branch(es) ahead of upstream but already on some remote"
has "summary says all pushed" "Everything is committed and pushed."

echo "# upstream deleted"
G="$TMP/gone"
new_repo "$G/repo"
q -C "$G/repo" checkout -b topic
commit "$G/repo" topic.txt
q -C "$G/repo" push -u origin topic
q -C "$G/repo" push origin --delete topic
run --tsv "$G"
rc_is "deleted upstream exits 1" 1
has   "says the upstream is gone" "topic${TAB}1 commit(s) on no remote (upstream origin/topic is gone)"

echo "# stash"
S="$TMP/stash"
new_repo "$S/repo"
echo wip >>"$S/repo/file.txt"
q -C "$S/repo" stash
run --tsv "$S"
rc_is   "stash in a clean tree exits 1" 1
rows_is "one STASH row" STASH 1
rows_is "tree is not dirty" DIRTY 0
has     "counts stashes" "1 stash(es)"
cp "$S/repo/.git/refs/stash" "$TMP/stash.good"
# A stash ref that points at an object which does not exist.
echo 1111111111111111111111111111111111111111 >"$S/repo/.git/refs/stash"
run --tsv "$S"
rc_is   "unreadable stash is not clean" 2
has     "and says so" "cannot read the stashes"
cp "$TMP/stash.good" "$S/repo/.git/refs/stash"

echo "# damaged refs"
K="$TMP/damaged"
new_repo "$K/repo"
q -C "$K/repo" checkout -b side
commit "$K/repo" side.txt
q -C "$K/repo" checkout main
# What a power cut can leave behind: a ref file with nothing in it.
: >"$K/repo/.git/refs/heads/side"
run "$K"
rc_is "damaged branch ref is not clean" 2
has   "and says so" "damaged branch or stash ref"
rm "$K/repo/.git/refs/heads/side"
echo garbage >"$K/repo/.git/refs/stash"
run "$K"
rc_is "damaged stash ref is not clean" 2

echo "# worktrees"
W="$TMP/worktrees"
new_repo "$W/repo"
q -C "$W/repo" checkout -b local-only
commit "$W/repo" local.txt
q -C "$W/repo" checkout main
q -C "$W/repo" worktree add -b second "$W/linked"
q -C "$W/repo" worktree add -b third "$W/other"
echo wip >>"$W/linked/file.txt"
run --tsv "$W"
rows_is "shared branch reported once, not per worktree" NOPUSH 1
has     "branch reported against the main worktree" "NOPUSH${TAB}$W/repo${TAB}local-only"
rows_is "only the dirty worktree is dirty" DIRTY 1
has     "dirty row names the linked worktree" "DIRTY${TAB}$W/linked${TAB}second"

echo "# detached HEAD"
H="$TMP/detached"
new_repo "$H/repo"
q -C "$H/repo" checkout --detach
run --tsv "$H"
rc_is "detached HEAD with nothing new exits 0" 0
commit "$H/repo" file.txt
run --tsv "$H"
rc_is "commit on detached HEAD exits 1" 1
has   "says it is detached" "commit(s) on no remote (detached HEAD, on no branch)"
echo wip >>"$H/repo/file.txt"
run --tsv "$H"
has   "dirty row shows detached@" "DIRTY${TAB}$H/repo${TAB}detached@"

echo "# branch name that is not UTF-8"
N="$TMP/bytes"
new_repo "$N/repo"
commit "$N/repo" file.txt
# Written straight into packed-refs: macOS refuses such a name as a file name.
printf '%s refs/heads/caf\351\n' "$(git -C "$N/repo" rev-parse HEAD)" >"$N/repo/.git/packed-refs.new"
git -C "$N/repo" for-each-ref --format='%(objectname) %(refname)' refs/remotes >>"$N/repo/.git/packed-refs.new"
mv "$N/repo/.git/packed-refs.new" "$N/repo/.git/packed-refs"
OUT=$(LC_ALL=C.UTF-8 "$BASH" "$TOOL" --tsv "$N" 2>&1); RC=$?
rows_is "both branches are reported" NOPUSH 2
rows_is "and nothing is lost on the way" ERROR 0

echo "# folders"
P="$TMP/pruned"
new_repo "$P/build"
new_repo "$P/my repo's copy"
mkdir -p "$P/node_modules"
new_repo "$P/node_modules/dependency"
echo x >"$P/build/x"
echo x >"$P/my repo's copy/x"
echo x >"$P/node_modules/dependency/x"
run --tsv "$P"
rows_is "repo named like a build folder is found, dependencies are not" DIRTY 2
run --tsv "$P" "$P/build"
rows_is "overlapping folders do not repeat rows" DIRTY 2
ln -s "$P" "$TMP/link"
run --tsv "$TMP/link"
rows_is "a symlinked folder is searched" DIRTY 2
OUT=$(cd "$TMP" && CDPATH="$HOME:$TMP" "$BASH" "$TOOL" --tsv pruned 2>&1); RC=$?
rows_is "relative folder with CDPATH exported" DIRTY 2
# On another machine scan.sh runs on its own, so it has to cope with CDPATH itself.
OUT=$(cd "$TMP" && CDPATH="$HOME:$TMP" "$BASH" "$ROOT/scan.sh" pruned 2>&1); RC=$?
has "scan.sh alone, with CDPATH exported" "DONE${TAB}2"
new_repo "$TMP/named/build/app"
run "$TMP/named/build"
has "a folder you name is searched whatever it is called" "clean (1 working tree(s))"
mkdir -p "$P/build/sub"
run "$P/build/sub"
rc_is "folder inside a repo exits 2" 2
has   "and says which repo" "is inside the repository at $P/build"
run "$TMP/no-such-folder"
rc_is "missing folder exits 2" 2
mkdir -p "$TMP/broken/repo/.git"
run "$TMP/broken"
rc_is "unreadable repo exits 2, not clean" 2
hasnt "and does not claim all is pushed" "Everything is committed and pushed."
# Inside another repository git would answer for the parent instead.
new_repo "$TMP/parent/outer"
mkdir -p "$TMP/parent/outer/inner/.git"
run "$TMP/parent"
has "broken repo inside another is reported" "has a .git folder that git cannot read"

echo "# read only"
R="$TMP/readonly"
new_repo "$R/repo"
touch -t 203001010000 "$R/repo/file.txt"
before=$(cksum "$R/repo/.git/index")
run "$R"
if [ "$before" = "$(cksum "$R/repo/.git/index")" ]; then ok "index is not rewritten"; else fail "index is not rewritten"; fi
GIT_DIR="$S/repo/.git" run --tsv "$C"
rc_is "GIT_DIR from a hook is ignored" 0

# A repository can name a program for git to run as its file system monitor.
printf '#!/bin/sh\n: >"%s"\n' "$TMP/monitor.ran" >"$TMP/monitor"
chmod +x "$TMP/monitor"
q -C "$R/repo" config core.fsmonitor "$TMP/monitor"
run "$R"
if [ ! -e "$TMP/monitor.ran" ]; then ok "core.fsmonitor is not run"; else fail "core.fsmonitor is not run"; fi

echo "# usage and config"
run
rc_is "no folders and no config exits 2" 2
has   "and explains" "nothing to scan"
run --nonsense
rc_is "unknown option exits 2" 2
run --config "$TMP/absent"
rc_is "missing config file exits 2" 2
printf 'local relative/path\n' >"$TMP/bad.conf"
run --config "$TMP/bad.conf"
has "relative folder in config is refused" "folder must start with / or ~"

new_repo "$HOME/projects/mine"
echo wip >"$HOME/projects/mine/wip.txt"
mkdir -p "$XDG_CONFIG_HOME/git-outstanding-af"
printf '# comment\r\n\r\nlocal ~/projects\r\nlocal %s\n' "$S" >"$XDG_CONFIG_HOME/git-outstanding-af/config"
run --tsv
rc_is   "default config is used" 1
rows_is "tilde folder" DIRTY 1
rows_is "second folder" STASH 1
ln -s "$TOOL" "$TMP/installed"
OUT=$("$BASH" "$TMP/installed" --tsv "$S" 2>&1); RC=$?
rc_is "works through a symlink" 1

echo "# other machines (stand-in ssh)"
mkdir -p "$TMP/bin"
cat >"$TMP/bin/ssh" <<'EOF'
#!/bin/sh
# Stand-in: skip options, then take the machine name and the remote command.
while [ "$1" != "--" ]; do shift; done
machine=$2
command=$3
case "$machine" in
  offline) echo "ssh: connect to host offline: timed out" >&2; exit 255 ;;
  nobash)  cat >/dev/null; exit 127 ;;
  *)       printf "login banner"; exec sh -c "$command" ;;
esac
EOF
chmod +x "$TMP/bin/ssh"
PATH="$TMP/bin:$PATH"

printf 'build.example.com %s\nbuild.example.com %s\n' "$S" "$P/my repo's copy" >"$TMP/remote.conf"
run --tsv --config "$TMP/remote.conf"
rc_is   "remote findings exit 1" 1
has     "rows carry the machine name" "build.example.com${TAB}STASH${TAB}$S/repo"
rows_is "remote folder with spaces and quotes" DIRTY 1
hasnt   "banner text is dropped" "login banner"

printf 'offline %s\nlocal %s\n' "$S" "$C" >"$TMP/off.conf"
run --config "$TMP/off.conf"
rc_is "unreachable and otherwise clean exits 2" 2
has   "names the unreachable machine" "unreachable over ssh"
has   "still scans the others" "== local"
hasnt "does not claim all is pushed" "Everything is committed and pushed."
run --config "$TMP/off.conf" --host local
rc_is "--host limits the machines" 0
run --tsv --config "$TMP/remote.conf" --host build.example.com --host build.example.com
rows_is "a repeated --host is scanned once" STASH 1
run --config "$TMP/off.conf" --host elsewhere
rc_is "unknown --host exits 2" 2

printf 'nobash %s\n' "$S" >"$TMP/nobash.conf"
run --config "$TMP/nobash.conf"
rc_is "a scan that fails is not clean" 2
has   "says it did not finish" "scan did not finish (exit status 127)"

printf '#!/bin/sh\n: >"%s"\nexec "%s" "$@"\n' "$TMP/shell.used" "$BASH" >"$TMP/bin/my-bash"
chmod +x "$TMP/bin/my-bash"
printf 'dom\\nbox %s\nshell dom\\nbox my-bash -s\n' "$S" >"$TMP/shell.conf"
run --tsv --config "$TMP/shell.conf"
rc_is "custom remote shell scans" 1
if [ -f "$TMP/shell.used" ]; then ok "custom remote shell is used"; else fail "custom remote shell is used"; fi
has   "backslash in a machine name is kept" "dom\\nbox${TAB}STASH"

#----------------------------------------------------------------------
printf '\n%s passed, %s failed (bash %s, %s)\n' "$PASSED" "$FAILED" "$BASH_VERSION" "$(git --version)"
[ "$FAILED" -eq 0 ]
