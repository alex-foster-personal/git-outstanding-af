#!/usr/bin/env bash
#
# scan.sh -- find git work that exists in only one place, on this machine.
#
# Usage: scan.sh FOLDER [FOLDER...]
#
# git-outstanding-af runs this file locally, or sends it over ssh to another
# machine, so it has to stand alone and work in bash 3.2 and later.
#
# Output is one tab-separated row per finding, KIND REPO BRANCH DETAIL:
#   DIRTY   changes in a working tree that are in no commit
#   NOPUSH  commits that are on no remote
#   STASH   stashed changes, which are never pushed
#   AHEAD   ahead of upstream, but every commit is already on some remote
#   ERROR   something that could not be checked
# The last line is "DONE <number of working trees>". Without it the scan did not
# finish.
#
# It never writes to a repository: no fetch, no gc, no index refresh.
set -uo pipefail

# These are set inside git hooks and would override "git -C".
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_NAMESPACE
# A partial clone must not download missing objects because of a scan.
export GIT_NO_LAZY_FETCH=1
# An exported CDPATH would send a relative "cd" somewhere else, and print it.
unset CDPATH
# Plain bytes and untranslated git messages, on whatever machine this runs.
export LC_ALL=C

TAB=$'\t'
NL=$'\n'

# Folders that are not searched, unless the folder is itself a repository.
PRUNE_DIRS=(
  node_modules .venv venv env .next .nuxt dist build target vendor
  __pycache__ .tox .terraform Pods .gradle .cargo .pnpm-store .yarn
  Library .Trash .cache .npm .bun DerivedData .mypy_cache .pytest_cache
)

_git() {
  local dir="$1"
  shift
  git --no-optional-locks -c core.fsmonitor=false -C "$dir" "$@"
}

_emit() { printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4"; }

_find_repos() {
  local root="$1" names=() d
  for d in "${PRUNE_DIRS[@]}"; do names+=( -name "$d" -o ); done
  unset "names[$((${#names[@]} - 1))]"
  # .git is a folder in a normal clone and a file in a linked worktree.
  # -mindepth 1: a folder you asked for is searched whatever it is called.
  find "$root" -mindepth 1 \
    \( -name .git -prune -print \) -o \
    \( -type d \( "${names[@]}" \) ! -exec test -e '{}/.git' \; -prune \) 2>/dev/null
}

_branch() {
  _git "$1" symbolic-ref --short -q HEAD 2>/dev/null \
    || printf 'detached@%s' "$(_git "$1" rev-parse --short HEAD 2>/dev/null)"
}

# Things that belong to one working tree.
_report_worktree() {
  local repo="$1" porcelain staged unstaged untracked count
  if ! porcelain=$(_git "$repo" status --porcelain --untracked-files=normal 2>/dev/null); then
    _emit ERROR "$repo" - "git status failed, run it there to see why"
    return 1
  fi

  if [ -n "$porcelain" ]; then
    staged=$(printf '%s\n' "$porcelain" | grep -c '^[MTARCDU]')
    unstaged=$(printf '%s\n' "$porcelain" | grep -c '^.[MTADRCU]')
    untracked=$(printf '%s\n' "$porcelain" | grep -c '^??')
    _emit DIRTY "$repo" "$(_branch "$repo")" "staged=$staged unstaged=$unstaged untracked=$untracked"
  fi

  # Commits made on a detached HEAD belong to no branch, so the branch check
  # below cannot see them.
  if ! _git "$repo" symbolic-ref -q HEAD >/dev/null 2>&1; then
    if ! count=$(_git "$repo" rev-list --count HEAD --not --branches --remotes 2>/dev/null); then
      _emit ERROR "$repo" - "cannot read the detached HEAD"
    elif [ "$count" -gt 0 ]; then
      _emit NOPUSH "$repo" "$(_branch "$repo")" "$count commit(s) on no remote (detached HEAD, on no branch)"
    fi
  fi
  return 0
}

# Things shared by every linked worktree of a repository: branches and stashes.
_report_shared() {
  local repo="$1" refs ref upstream branch unmerged ahead note stashes warnings

  # git skips a ref it cannot read with only a warning, and still exits 0.
  warnings=$(_git "$repo" for-each-ref refs/heads refs/stash 2>&1 >/dev/null)
  case "$warnings" in
    *"ignoring "*broken*) _emit ERROR "$repo" - "has a damaged branch or stash ref, run git fsck there" ;;
  esac

  # No refs/stash means no stashes. One that cannot be counted is not "none".
  if _git "$repo" rev-parse -q --verify refs/stash >/dev/null 2>&1; then
    if ! stashes=$(_git "$repo" rev-list --walk-reflogs --count refs/stash 2>/dev/null); then
      _emit ERROR "$repo" - "cannot read the stashes"
    elif [ "$stashes" -gt 0 ]; then
      _emit STASH "$repo" - "$stashes stash(es)"
    fi
  fi

  if ! refs=$(_git "$repo" for-each-ref --format='%(refname)%09%(upstream:short)' refs/heads 2>/dev/null); then
    _emit ERROR "$repo" - "cannot list branches"
    return 0
  fi

  while IFS="$TAB" read -r ref upstream; do
    [ -z "$ref" ] && continue
    branch="${ref#refs/heads/}"
    # The test that matters is the same for every branch: are its commits on
    # any remote? The upstream only adds detail.
    if ! unmerged=$(_git "$repo" rev-list --count "$ref" --not --remotes 2>/dev/null); then
      _emit ERROR "$repo" "$branch" "cannot read this branch"
      continue
    fi
    ahead=0
    note="no upstream"
    if [ -n "$upstream" ]; then
      if ahead=$(_git "$repo" rev-list --count "$upstream..$ref" 2>/dev/null); then
        note="ahead $ahead of $upstream"
      else
        ahead=0
        note="upstream $upstream is gone"
      fi
    fi
    if [ "$unmerged" -gt 0 ]; then
      _emit NOPUSH "$repo" "$branch" "$unmerged commit(s) on no remote ($note)"
    elif [ "$ahead" -gt 0 ]; then
      _emit AHEAD "$repo" "$branch" "$ahead ahead of $upstream, but all commits exist on some remote"
    fi
  done <<<"$refs"
}

SEEN_REPOS="$NL"
SEEN_COMMON="$NL"
N_REPOS=0

_scan_repo() {
  local repo="$1" common main
  case "$SEEN_REPOS" in *"$NL$repo$NL"*) return 0 ;; esac
  SEEN_REPOS="$SEEN_REPOS$repo$NL"

  # git would silently use a parent repository if this .git folder is broken.
  if [ -d "$repo/.git" ] && [ ! -f "$repo/.git/HEAD" ]; then
    _emit ERROR "$repo" - "has a .git folder that git cannot read"
    return 0
  fi

  N_REPOS=$((N_REPOS + 1))
  _report_worktree "$repo" || return 0

  if ! common=$(cd "$repo" && cd "$(_git . rev-parse --git-common-dir)" && pwd -P); then
    _emit ERROR "$repo" - "cannot locate the repository"
    return 0
  fi
  case "$SEEN_COMMON" in *"$NL$common$NL"*) return 0 ;; esac
  SEEN_COMMON="$SEEN_COMMON$common$NL"

  # Report branches against the main working tree, wherever we came in from.
  case "$common" in
    */.git) main="${common%/.git}" ;;
    *)      main="$repo" ;;
  esac
  _report_shared "$main"
}

_scan_root() {
  local root="$1" found gitpath top
  # shellcheck disable=SC2088  # literal ~ from the config file
  case "$root" in
    "~")   root="$HOME" ;;
    "~/"*) root="$HOME/${root#??}" ;;
    -*)    root="./$root" ;;  # "cd -" means something else
  esac
  if [ ! -d "$root" ]; then
    _emit ERROR "$root" - "folder not found"
    return 0
  fi
  if ! root=$(cd "$root" && pwd -P); then
    _emit ERROR "$1" - "cannot open folder"
    return 0
  fi

  found=$(_find_repos "$root") || _emit ERROR "$root" - "some folders inside could not be read"

  if [ -z "$found" ]; then
    if top=$(_git "$root" rev-parse --show-toplevel 2>/dev/null) && [ -n "$top" ]; then
      _emit ERROR "$root" - "is inside the repository at $top, pass that folder instead"
    fi
    return 0
  fi

  while IFS= read -r gitpath; do
    [ -n "$gitpath" ] && _scan_repo "${gitpath%/.git}"
  done <<<"$found"
}

main() {
  if [ $# -eq 0 ]; then
    echo "usage: scan.sh FOLDER [FOLDER...]" >&2
    exit 2
  fi
  if ! command -v git >/dev/null 2>&1; then
    echo "scan.sh: git is not installed on this machine" >&2
    exit 2
  fi
  local root
  # Ends any unfinished line, such as a login banner, so no row is joined to it.
  printf '\n'
  for root in "$@"; do
    _scan_root "$root"
  done
  printf 'DONE\t%s\n' "$N_REPOS"
}

main "$@"
