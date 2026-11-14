#!/bin/zsh
# Tests for git-branches-feature-switch. Builds throwaway repos (bare 'oss' remote, a
# work clone with worktrees) under a temp dir and asserts exit codes and output.
#
# Usage: test/test.sh [name-filter]

SCRIPT="${0:A:h:h}/git-branches-feature-switch"
FILTER="$1"
pass=0
fail=0
out=""
rc=0

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_EDITOR=true

# $R root, $W work clone (on 7.0.x), worktree $R/wt-main on main, $R/wt-act on embargoed/active/7.0.x
setup() {
	R=$(mktemp -d); R=${R:A}
	W=$R/work
	git init -q --bare -b main $R/oss.git
	git init -q -b main $R/seed
	echo base > $R/seed/f; git -C $R/seed add f; git -C $R/seed commit -qm base
	git -C $R/seed branch 7.0.x
	git -C $R/seed branch embargoed/active/7.0.x
	git -C $R/seed remote add oss $R/oss.git
	git -C $R/seed push -q oss main 7.0.x embargoed/active/7.0.x
	git clone -q -o oss $R/oss.git $W 2>/dev/null
	git -C $W branch -q --track 7.0.x oss/7.0.x
	git -C $W branch -q --track embargoed/active/7.0.x oss/embargoed/active/7.0.x
	git -C $W checkout -q 7.0.x
	git -C $W worktree add -q $R/wt-main main
	git -C $W worktree add -q $R/wt-act embargoed/active/7.0.x
	# the upstream moves on after the clone
	echo up >> $R/seed/f; git -C $R/seed commit -qam up; git -C $R/seed push -q oss main
	git -C $W fetch -q oss
}

run() {
	set +e
	out=$(cd $W && $SCRIPT "$@" 2>&1)
	rc=$?
	set -e
	[[ -n "$DEBUG" ]] && { echo "  \$ gbbfs $*  (rc $rc)"; print -r -- "$out" | sed 's/^/    | /' }
	return 0
}

expect_rc() { [[ $rc -eq $1 ]] || { echo "    expected rc $1, got $rc"; echo "${out}" | sed 's/^/      | /'; return 1; } }
expect_out() { print -r -- "$out" | grep -qE -- "$1" || { echo "    expected output to match: $1"; echo "${out}" | sed 's/^/      | /'; return 1; } }
reject_out() { print -r -- "$out" | grep -qE -- "$1" && { echo "    output must not match: $1"; echo "${out}" | sed 's/^/      | /'; return 1; }; return 0 }
branch_of() { git -C $1 rev-parse --abbrev-ref HEAD }
sha() { git -C $W rev-parse "$1" }

t() {
	local name="$1"
	[[ -n "$FILTER" && "$name" != *$FILTER* ]] && return
	setup
	( set -e; [[ -n "$TRACE" ]] && set -x; eval "$2" )
	if [[ $? -eq 0 ]]; then
		echo "ok   $name"; (( pass++ ))
	else
		echo "FAIL $name"; (( fail++ ))
	fi
	rm -rf $R
}

t "args: none, unknown option, local without create, create with back, bare name" '
	run; expect_rc 1; expect_out "At least one feature branch"
	run -x a; expect_rc 1; expect_out "Unknown option"
	run --local feature/7.0.x/b; expect_rc 1; expect_out "--local only applies with --create"
	run --back --create; expect_rc 1; expect_out "cannot be used with --back"
	run bug1; expect_rc 1; expect_out "not a feature branch name"
'

t "create from the upstream, no upstream of its own, switches the worktree of the real branch" '
	run -c feature/7.0.x/bug1 feature/main/bug1; expect_rc 0
	expect_out "Plan:"
	expect_out "7.0.x -> feature/7.0.x/bug1 +create from oss/7.0.x"
	expect_out "main +-> feature/main/bug1 +create from oss/main"
	expect_out "Done. Switched 2 worktrees."
	[[ $(branch_of $W) == feature/7.0.x/bug1 ]]
	[[ $(branch_of $R/wt-main) == feature/main/bug1 ]]
	[[ $(sha feature/main/bug1) == $(sha oss/main) ]]
	[[ $(sha feature/main/bug1) != $(sha main) ]]
	[[ -z $(git -C $W config branch.feature/main/bug1.remote) ]]
'

t "create --local starts from the local branch" '
	run -c --local feature/main/bug1; expect_rc 0
	expect_out "create from main"
	[[ $(sha feature/main/bug1) == $(sha main) ]]
'

t "embargoed feature branch name" '
	run -c embargoed/active/feature/7.0.x/bug1; expect_rc 0
	[[ $(branch_of $R/wt-act) == embargoed/active/feature/7.0.x/bug1 ]]
'

t "missing feature branch without create is a problem, a glob matches existing ones" '
	run feature/7.0.x/bug1; expect_rc 1; expect_out "does not exist \(use --create\)"
	git -C $W branch feature/7.0.x/bug1 7.0.x
	git -C $W branch feature/main/bug1 main
	run "feature/*/bug1"; expect_rc 0
	[[ $(branch_of $W) == feature/7.0.x/bug1 ]]
	[[ $(branch_of $R/wt-main) == feature/main/bug1 ]]
	run "nothing/*"; expect_rc 1; expect_out "matches no local branch"
'

t "problems are reported together and nothing changes" '
	echo x > $R/wt-main/untracked
	run -c feature/7.0.x/bug1 feature/main/bug1 feature/9.9.x/bug1; expect_rc 1
	expect_out "uncommitted changes"
	expect_out "9.9.x: branch does not exist locally"
	expect_out "Nothing was switched"
	[[ $(branch_of $W) == 7.0.x ]]
	! git -C $W show-ref --verify --quiet refs/heads/feature/7.0.x/bug1
'

t "real branch not checked out in any worktree" '
	git -C $W worktree remove $R/wt-main
	run -c feature/main/bug1; expect_rc 1
	expect_out "main: not checked out in any worktree"
'

t "dry run changes nothing" '
	run -n -c feature/7.0.x/bug1; expect_rc 0
	expect_out "Dry run, nothing was changed"
	[[ $(branch_of $W) == 7.0.x ]]
	! git -C $W show-ref --verify --quiet refs/heads/feature/7.0.x/bug1
'

t "already on the feature branch, and a feature branch checked out elsewhere" '
	run -c feature/7.0.x/bug1; expect_rc 0
	run feature/7.0.x/bug1; expect_rc 0; expect_out "Nothing to switch"
	git -C $W worktree add -q $R/wt-other -b feature/main/y main
	run feature/main/y; expect_rc 1
	expect_out "feature/main/y: checked out in $R/wt-other"
'

t "another feature branch of the same real branch is replaced in the same worktree" '
	run -c feature/7.0.x/one; expect_rc 0
	run -c feature/7.0.x/two; expect_rc 0
	[[ $(branch_of $W) == feature/7.0.x/two ]]
'

t "back: switches every worktree on a feature branch, keeps the branches" '
	run -c feature/7.0.x/bug1 feature/main/bug1; expect_rc 0
	run --back; expect_rc 0
	expect_out "feature/main/bug1 +-> main"
	expect_out "Done. Switched 2 worktrees."
	[[ $(branch_of $W) == 7.0.x ]]
	[[ $(branch_of $R/wt-main) == main ]]
	git -C $W show-ref --verify --quiet refs/heads/feature/main/bug1
	run --back; expect_rc 0; expect_out "nothing to switch back"
'

t "back: takes real branches and globs, rejects a feature branch name, fails on uncommitted changes" '
	run -c feature/7.0.x/bug1 feature/main/bug1; expect_rc 0
	run --back feature/main/bug1; expect_rc 1; expect_out "is a feature branch, give the real branch"
	echo x > $R/wt-main/untracked
	run --back main; expect_rc 1; expect_out "uncommitted changes"
	rm $R/wt-main/untracked
	run -n --back main; expect_rc 0; expect_out "Dry run"
	[[ $(branch_of $R/wt-main) == feature/main/bug1 ]]
	run --back "ma*"; expect_rc 0
	[[ $(branch_of $R/wt-main) == main ]]
	[[ $(branch_of $W) == feature/7.0.x/bug1 ]]
'

echo ""
echo "passed: $pass, failed: $fail"
[[ $fail -eq 0 ]]
