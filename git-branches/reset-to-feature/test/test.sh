#!/bin/zsh
# Tests for git-branches-reset-to-feature and the gbbrtfa wrapper.
#
# Usage: test/test.sh [name-filter]

SCRIPT="${0:A:h:h}/git-branches-reset-to-feature"
PLUGIN="${0:A:h:h}/reset-to-feature.plugin.zsh"
FILTER="$1"
pass=0
fail=0
out=""
rc=0

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_EDITOR=true

# $R root, $W work clone with branches 7.0.x main embargoed/active/main and their feature
# branches for bug1 (feature/7.0.x/bug1 is one commit ahead, feature/main/bug1 and
# embargoed/active/feature/main/bug1 are equal to their base).
setup() {
	R=$(mktemp -d); R=${R:A}
	W=$R/work
	git init -q -b main $W
	echo base > $W/f; git -C $W add f; git -C $W commit -qm base
	local b
	for b in 7.0.x embargoed/active/main; do git -C $W branch $b; done
	git -C $W branch feature/main/bug1
	git -C $W branch embargoed/active/feature/main/bug1 embargoed/active/main
	git -C $W branch feature/7.0.x/bug1 7.0.x
	commit_on $W feature/7.0.x/bug1 fix.txt
	git -C $W checkout -q main
}

commit_on() {
	git -C $1 checkout -q $2
	echo "$2 $RANDOM" >> $1/$3
	git -C $1 add $3
	git -C $1 commit -qm "change $3 on $2"
}

run() {
	set +e
	out=$(cd $W && $SCRIPT "$@" 2>&1)
	rc=$?
	set -e
	[[ -n "$DEBUG" ]] && { echo "  \$ git-branches-reset-to-feature $*  (rc $rc)"; print -r -- "$out" | sed 's/^/    | /' }
	return 0
}

run_a() {
	set +e
	mkdir -p $R/bin
	printf '#!/bin/sh\ncase "$*" in *oss*) echo "7.0.x main";; *) echo "";; esac\n' > $R/bin/spring-versions
	chmod +x $R/bin/spring-versions
	out=$(cd $W && zsh -c "source $PLUGIN; PATH=$R/bin:\$PATH; gbbrtfa \"\$@\"" _ "$@" 2>&1)
	rc=$?
	set -e
	[[ -n "$DEBUG" ]] && { echo "  \$ gbbrtfa $*  (rc $rc)"; print -r -- "$out" | sed 's/^/    | /' }
	return 0
}

expect_rc() { [[ $rc -eq $1 ]] || { echo "    expected rc $1, got $rc"; echo "${out}" | sed 's/^/      | /'; return 1; } }
expect_out() { print -r -- "$out" | grep -qE -- "$1" || { echo "    expected output to match: $1"; echo "${out}" | sed 's/^/      | /'; return 1; } }
reject_out() { print -r -- "$out" | grep -qE -- "$1" && { echo "    output must not match: $1"; echo "${out}" | sed 's/^/      | /'; return 1; }; return 0 }
sha() { git -C $W rev-parse "$1" }
branch_of() { git -C $1 rev-parse --abbrev-ref HEAD }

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

# ---------------------------------------------------------------------------
t "args: bare name, unknown option, duplicates, no feature branch in the worktree" '
	run bug1; expect_rc 1; expect_out "not a feature branch name"
	run -x; expect_rc 1; expect_out "Unknown option"
	run feature/7.0.x/bug1 feature/7.0.x/bug1; expect_rc 1; expect_out "more than once"
	run; expect_rc 1; expect_out "not a feature branch"
	run --undo; expect_rc 1; expect_out "--undo needs the FEATURE-BRANCH"
'

t "resets a branch that is not checked out, keeps the feature branch" '
	run feature/7.0.x/bug1; expect_rc 0
	expect_out "not checked out"
	[[ $(sha 7.0.x) == $(sha feature/7.0.x/bug1) ]]
	git -C $W show-ref --verify --quiet refs/heads/feature/7.0.x/bug1
	expect_out "Done. Reset 1 branch"
	expect_out "Undo: gbbrtf --undo feature/7.0.x/bug1"
'

t "no arguments: the feature branch of the current worktree, switched back to the real branch" '
	git -C $W checkout -q feature/7.0.x/bug1
	run; expect_rc 0
	expect_out "switching back from feature/7.0.x/bug1"
	[[ $(branch_of $W) == 7.0.x ]]
	[[ $(sha 7.0.x) == $(sha feature/7.0.x/bug1) ]]
	[[ -f $W/fix.txt ]]
'

t "the real branch checked out elsewhere is reset there" '
	git -C $W worktree add -q $R/wt 7.0.x
	run feature/7.0.x/bug1; expect_rc 0
	expect_out "in $R/wt"
	[[ -f $R/wt/fix.txt ]]
'

t "dry run changes nothing and prints the plan" '
	local before=$(sha 7.0.x)
	run -n feature/7.0.x/bug1; expect_rc 0
	expect_out "7.0.x +<- feature/7.0.x/bug1 +1 commit"
	expect_out "Dry run"
	[[ $(sha 7.0.x) == $before ]]
'

t "commits only on the real branch need --force and are listed" '
	commit_on $W 7.0.x lost.txt
	git -C $W checkout -q main
	local lost=$(sha 7.0.x)
	run feature/7.0.x/bug1; expect_rc 1
	expect_out "has 1 commit that feature/7.0.x/bug1 lacks"
	expect_out "Nothing was reset"
	[[ $(sha 7.0.x) == $lost ]]
	run --force feature/7.0.x/bug1; expect_rc 0
	expect_out "Discarded commits"
	expect_out "${lost[1,7]}"
	[[ $(sha 7.0.x) == $(sha feature/7.0.x/bug1) ]]
'

t "same commit is skipped" '
	run feature/main/bug1; expect_rc 0
	expect_out "same commit, skipped"
	expect_out "nothing to reset"
'

t "wildcards: feature branches, embargoed names, no match" '
	run "feature/*/bug1" "embargoed/*/feature/*/bug1"; expect_rc 0
	expect_out "7.0.x +<- feature/7.0.x/bug1"
	expect_out "main +<- feature/main/bug1"
	expect_out "embargoed/active/main +<- embargoed/active/feature/main/bug1"
	run "nothing/*"; expect_rc 1; expect_out "matches no local branch"
'

t "missing feature branch and missing real branch are errors, reported together" '
	git -C $W branch feature/9.9.x/bug1 main
	run feature/7.1.x/bug1 feature/9.9.x/bug1 feature/7.0.x/bug1; expect_rc 1
	expect_out "feature/7.1.x/bug1: feature branch does not exist"
	expect_out "9.9.x: branch does not exist locally"
	expect_out "Nothing was reset"
	[[ $(sha 7.0.x) != $(sha feature/7.0.x/bug1) ]]
'

t "uncommitted changes in a worktree fail everything" '
	git -C $W worktree add -q $R/wt 7.0.x
	echo x > $R/wt/untracked
	run feature/7.0.x/bug1 feature/main/bug1; expect_rc 1
	expect_out "7.0.x: working tree not clean"
	expect_out "Nothing was reset"
'

t "undo: restores the branch tip, dry run, moved branch needs --force-undo, second undo is a no-op" '
	commit_on $W 7.0.x lost.txt
	git -C $W checkout -q main
	local before=$(sha 7.0.x)
	run --force feature/7.0.x/bug1; expect_rc 0
	run --undo -n feature/7.0.x/bug1; expect_rc 0; expect_out "Would undo"; expect_out "Dry run, nothing was undone"
	run --undo feature/7.0.x/bug1; expect_rc 0
	[[ $(sha 7.0.x) == $before ]]
	run --undo feature/7.0.x/bug1; expect_rc 0; expect_out "already at"
	run --force feature/7.0.x/bug1; expect_rc 0
	commit_on $W 7.0.x later.txt
	git -C $W checkout -q main
	run --undo feature/7.0.x/bug1; expect_rc 1; expect_out "has moved since the reset"
	run --force-undo feature/7.0.x/bug1; expect_rc 0
	[[ $(sha 7.0.x) == $before ]]
'

t "undo: a reset done in a worktree is restored there, no reset in the reflog is skipped" '
	git -C $W checkout -q feature/7.0.x/bug1
	local before=$(sha 7.0.x)
	run; expect_rc 0
	run --undo feature/7.0.x/bug1; expect_rc 0
	expect_out "Restoring 7.0.x in"
	[[ $(sha 7.0.x) == $before ]]
	run --undo feature/main/bug1; expect_rc 0
	expect_out "no reset found in the reflog, skipped"
'

t "gbbrtfa: every branch from the feature name, --start" '
	local g r
	for r in frozen active; do
		for g in 7.0.x main; do
			git -C $W branch -q embargoed/$r/$g main 2>/dev/null || true
			git -C $W branch -q embargoed/$r/feature/$g/bug1 embargoed/$r/$g 2>/dev/null || true
		done
	done
	run_a -n bug1; expect_rc 0
	expect_out "7.0.x +<- feature/7.0.x/bug1"
	expect_out "embargoed/frozen/7.0.x +<- embargoed/frozen/feature/7.0.x/bug1"
	run_a -n --start main bug1; expect_rc 0
	expect_out "main +<- feature/main/bug1"
	reject_out "<- feature/7.0.x/bug1"
	run_a bug1; expect_rc 0
	[[ $(sha 7.0.x) == $(sha feature/7.0.x/bug1) ]]
	run_a --start nope bug1; expect_rc 1; expect_out "is not one of the branches"
'

t "gbbrtfa: no name, two names" '
	run_a; expect_rc 1; expect_out "Usage: gbbrtfa"
	run_a a b; expect_rc 1; expect_out "only one NAME"
'

echo ""
echo "passed: $pass, failed: $fail"
[[ $fail -eq 0 ]]
