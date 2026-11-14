#!/bin/zsh
# Tests for git-branches-feature-delete. Builds throwaway repos (bare 'oss' and 'fork'
# remotes, a work clone with a worktree) under a temp dir. gh is a stub on the PATH.
#
# Usage: test/test.sh [name-filter]

SCRIPT="${0:A:h:h}/git-branches-feature-delete"
FILTER="$1"
pass=0
fail=0
out=""
rc=0

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_EDITOR=true

# $R root, $W work clone (on 7.0.x), worktree $R/wt-main on main. Branches 7.0.x and main (tracking oss).
# $R/bin/gh is a stub: it prints the content of $R/prs-<head> (the open PR numbers of that head branch, sanitized)
setup() {
	R=$(mktemp -d); R=${R:A}
	W=$R/work
	git init -q --bare -b main $R/oss.git
	git init -q --bare -b main $R/fork.git
	git init -q -b main $R/seed
	echo base > $R/seed/f; git -C $R/seed add f; git -C $R/seed commit -qm base
	git -C $R/seed branch 7.0.x
	git -C $R/seed remote add oss $R/oss.git
	git -C $R/seed push -q oss main 7.0.x
	git clone -q -o oss $R/oss.git $W 2>/dev/null
	git -C $W remote add fork $R/fork.git
	git -C $W branch -q --track 7.0.x oss/7.0.x
	git -C $W checkout -q 7.0.x
	git -C $W worktree add -q $R/wt-main main
	mkdir $R/bin
	cat > $R/bin/gh <<'EOT'
#!/bin/zsh
# gh pr list [-R repo] --head BRANCH ...
head=""
while (( $# )); do
	[[ $1 == --head ]] && head=$2
	shift
done
f="$PRS_DIR/prs-${head//\//_}"
[[ -f $f ]] && cat $f
exit 0
EOT
	chmod +x $R/bin/gh
}

# commit FILE on a new feature branch FB from BASE, without checking it out in the worktrees
mkfeature() {
	local fb=$1 base=$2
	git -C $W branch -q $fb $base
	git -C $W worktree add -q $R/tmp-$$ $fb
	echo "$fb" >> $R/tmp-$$/$fb:t.txt
	git -C $R/tmp-$$ add -A
	git -C $R/tmp-$$ commit -qm "work on $fb"
	git -C $W worktree remove $R/tmp-$$
}

run() {
	set +e
	out=$(cd $W && PRS_DIR=$R PATH=$R/bin:$PATH $SCRIPT "$@" 2>&1)
	rc=$?
	set -e
	[[ -n "$DEBUG" ]] && { echo "  \$ gbbfd $*  (rc $rc)"; print -r -- "$out" | sed 's/^/    | /' }
	return 0
}

expect_rc() { [[ $rc -eq $1 ]] || { echo "    expected rc $1, got $rc"; echo "${out}" | sed 's/^/      | /'; return 1; } }
expect_out() { print -r -- "$out" | grep -qE -- "$1" || { echo "    expected output to match: $1"; echo "${out}" | sed 's/^/      | /'; return 1; } }
reject_out() { print -r -- "$out" | grep -qE -- "$1" && { echo "    output must not match: $1"; echo "${out}" | sed 's/^/      | /'; return 1; }; return 0 }
has_local() { git -C $W show-ref --verify --quiet refs/heads/$1 }
has_remote() { git -C $R/$1.git show-ref --verify --quiet refs/heads/$2 }
push_to() { git -C $W push -q $1 $2 }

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

t "args: none, unknown option, bare name" '
	run; expect_rc 1; expect_out "At least one feature branch"
	run -x a; expect_rc 1; expect_out "Unknown option"
	run bug1; expect_rc 1; expect_out "not a feature branch name"
'

t "default is local only, merged branches are deleted" '
	git -C $W branch feature/7.0.x/bug1 7.0.x
	git -C $W branch feature/main/bug1 main
	push_to fork feature/7.0.x/bug1
	run "feature/*/bug1"; expect_rc 0
	expect_out "Plan:"
	expect_out "feature/7.0.x/bug1 +local +merged into 7.0.x"
	expect_out "Done. Deleted 2 local and 0 remote"
	! has_local feature/7.0.x/bug1
	! has_local feature/main/bug1
	has_remote fork feature/7.0.x/bug1
'

t "remote only needs --remote, finds the remote by the name, keeps the local branch" '
	git -C $W branch feature/7.0.x/bug1 7.0.x
	push_to fork feature/7.0.x/bug1
	git -C $W fetch -q fork
	run --remote feature/7.0.x/bug1; expect_rc 0
	expect_out "fork/feature/7.0.x/bug1"
	expect_out "Done. Deleted 0 local and 1 remote"
	! has_remote fork feature/7.0.x/bug1
	has_local feature/7.0.x/bug1
'

t "--local --remote deletes both" '
	git -C $W branch embargoed/active/feature/7.0.x/bug1 7.0.x
	git -C $W branch embargoed/active/7.0.x 7.0.x
	push_to fork embargoed/active/feature/7.0.x/bug1
	git -C $W fetch -q fork
	run --local --remote embargoed/active/feature/7.0.x/bug1; expect_rc 0
	expect_out "local, fork/embargoed/active/feature/7.0.x/bug1"
	! has_local embargoed/active/feature/7.0.x/bug1
	! has_remote fork embargoed/active/feature/7.0.x/bug1
'

t "unmerged branch needs --force" '
	mkfeature feature/7.0.x/bug1 7.0.x
	run feature/7.0.x/bug1; expect_rc 1
	expect_out "not merged into 7.0.x, use --force"
	expect_out "Nothing was deleted"
	has_local feature/7.0.x/bug1
	run --force feature/7.0.x/bug1; expect_rc 0
	expect_out "NOT merged"
	! has_local feature/7.0.x/bug1
'

t "checked out in a worktree stops the deletion" '
	git -C $W branch feature/main/bug1 main
	git -C $R/wt-main checkout -q feature/main/bug1
	run feature/main/bug1; expect_rc 1
	expect_out "checked out in $R/wt-main, run gbbfs --back first"
	has_local feature/main/bug1
'

t "open PR blocks remote deletion, not local deletion" '
	git -C $W branch feature/7.0.x/bug1 7.0.x
	push_to fork feature/7.0.x/bug1
	git -C $W fetch -q fork
	echo 123 > $R/prs-feature_7.0.x_bug1
	run --remote feature/7.0.x/bug1; expect_rc 1
	expect_out "fork/feature/7.0.x/bug1: open PR #123 blocks remote deletion"
	has_remote fork feature/7.0.x/bug1
	run feature/7.0.x/bug1; expect_rc 0
	! has_local feature/7.0.x/bug1
'

t "all problems are reported together" '
	mkfeature feature/7.0.x/bug1 7.0.x
	git -C $W branch feature/main/bug1 main
	git -C $R/wt-main checkout -q feature/main/bug1
	run "feature/*/bug1"; expect_rc 1
	expect_out "2 problem"
	expect_out "feature/7.0.x/bug1: not merged"
	expect_out "feature/main/bug1: checked out"
'

t "missing branches are skipped and listed, nothing matching is an error" '
	git -C $W branch feature/7.0.x/bug1 7.0.x
	run feature/7.0.x/bug1 feature/main/bug1; expect_rc 0
	expect_out "Skipped, not found: feature/main/bug1"
	run feature/main/bug1 "feature/*/nothing"; expect_rc 1
	expect_out "no feature branch matches"
	expect_out "Skipped, not found: feature/main/bug1, feature/\*/nothing \(no match\)"
'

t "a branch only on the remote is skipped without --remote" '
	git -C $W branch feature/7.0.x/bug1 7.0.x
	push_to fork feature/7.0.x/bug1
	git -C $W branch -q -D feature/7.0.x/bug1
	git -C $W fetch -q fork
	run feature/7.0.x/bug1; expect_rc 1; expect_out "no feature branch matches"
	run --remote feature/7.0.x/bug1; expect_rc 0
	! has_remote fork feature/7.0.x/bug1
'

t "dry run deletes nothing" '
	git -C $W branch feature/7.0.x/bug1 7.0.x
	push_to fork feature/7.0.x/bug1
	git -C $W fetch -q fork
	run -n --local --remote feature/7.0.x/bug1; expect_rc 0
	expect_out "Dry run, nothing was deleted"
	has_local feature/7.0.x/bug1
	has_remote fork feature/7.0.x/bug1
'

echo ""
echo "passed: $pass, failed: $fail"
[[ $fail -eq 0 ]]
