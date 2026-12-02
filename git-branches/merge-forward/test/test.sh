#!/bin/zsh
# Tests for git-branches-merge-forward. Builds throwaway repos (bare 'oss' and
# 'commercial' remotes, a seed repo that pushes to them, and a 'work' clone)
# under a temp dir and asserts exit codes and output.
#
# Usage: test/test.sh [name-filter]

SCRIPT="${0:A:h:h}/git-branches-merge-forward"
PLUGIN="${0:A:h:h}/merge-forward.plugin.zsh"
FILTER="$1"
pass=0
fail=0
out=""
rc=0

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_EDITOR=true

# ---- signing ----
# one SSH key for the whole run; every fixture signs with it ($W gets gpg.format=ssh)
KEYDIR=$(mktemp -d); KEY=$KEYDIR/key
ssh-keygen -q -t ed25519 -N "" -C t -f $KEY
trap 'rm -rf $KEYDIR' EXIT

# ---- fixture ----
# $R root, $S seed repo, $W work clone. Branches: 7.0.x main (oss);
# embargoed/{frozen,active}/{7.0.x,main} (commercial).
setup() {
	R=$(mktemp -d); R=${R:A}
	S=$R/seed; W=$R/work
	git init -q --bare -b main $R/oss.git
	git init -q --bare -b main $R/commercial.git
	git init -q -b main $S
	git -C $S remote add oss $R/oss.git
	git -C $S remote add commercial $R/commercial.git
	echo base > $S/f; git -C $S add f; git -C $S commit -qm base
	git -C $S branch 7.0.x
	local g role
	for g in 7.0.x main; do
		for role in frozen active; do git -C $S branch embargoed/$role/$g $g; done
	done
	for g in 6.3.x 6.4.x; do git -C $S branch embargoed/lts/$g 7.0.x; done
	git -C $S checkout -q main
	git -C $S push -q oss main 7.0.x
	git -C $S push -q commercial 'refs/heads/embargoed/*'
	git clone -q -o oss $R/oss.git $W 2>/dev/null
	git -C $W remote add commercial $R/commercial.git
	git -C $W fetch -q commercial
	git -C $W branch -q --track 7.0.x oss/7.0.x
	for g in 7.0.x main; do
		for role in frozen active; do
			git -C $W branch -q --track embargoed/$role/$g commercial/embargoed/$role/$g
		done
	done
	for g in 6.3.x 6.4.x; do git -C $W branch -q --track embargoed/lts/$g commercial/embargoed/lts/$g; done
	git -C $W checkout -q 7.0.x
	git init -q --bare -b main $R/fork.git
	git -C $W remote add fork $R/fork.git
	git -C $W config gpg.format ssh
	git -C $W config user.signingkey $KEY
}

# commit FILE on BRANCH in dir DIR (checks the branch out there)
commit_on() {
	git -C $1 checkout -q $2
	echo "$2 $RANDOM" >> $1/$3
	git -C $1 add $3
	git -C $1 commit -qm "change $3 on $2"
}

# Nothing is fetched by the plugin, so fetch like git-branches-fetch would (unless NOFETCH=1)
run() {
	set +e
	[[ -z "$NOFETCH" ]] && git -C $W fetch -q --all
	out=$(cd $W && $SCRIPT "$@" 2>&1)
	rc=$?
	set -e
	[[ -n "$DEBUG" ]] && { echo "  \$ git-branches-merge-forward $*  (rc $rc)"; print -r -- "$out" | sed 's/^/    | /' }
	return 0
}

# Runs gbbmfa (the plugin function) in the work clone with a fake spring-versions listing the branches in $OSS
run_a() {
	set +e
	mkdir -p $R/bin
	cat > $R/bin/spring-versions <<EOF
#!/bin/sh
case "\$*" in *commercial*) echo "${LTS:-6.3.x 6.4.x}";; *) echo "${OSS:-7.0.x main}";; esac
EOF
	chmod +x $R/bin/spring-versions
	[[ -z "$NOFETCH" ]] && git -C $W fetch -q --all
	out=$(cd $W && zsh -c "source $PLUGIN; PATH=$R/bin:\$PATH; gbbmfa \"\$@\"" _ "$@" 2>&1)
	rc=$?
	set -e
	[[ -n "$DEBUG" ]] && { echo "  \$ gbbmfa $*  (rc $rc)"; print -r -- "$out" | sed 's/^/    | /' }
	return 0
}

has_upstream() { [[ -n "$(git -C $W config branch.$1.remote)" ]] }

expect_rc() { [[ $rc -eq $1 ]] || { echo "    expected rc $1, got $rc"; echo "${out}" | sed 's/^/      | /'; return 1; } }
expect_out() { print -r -- "$out" | grep -qE -- "$1" || { echo "    expected output to match: $1"; echo "${out}" | sed 's/^/      | /'; return 1; } }
reject_out() { print -r -- "$out" | grep -qE -- "$1" && { echo "    output must not match: $1"; echo "${out}" | sed 's/^/      | /'; return 1; }; return 0 }
lacks_file() { ! git -C $W show "$1:$2" > /dev/null 2>&1 }
has_file() { git -C $W show "$1:$2" > /dev/null 2>&1 }
not_contains() { ! git -C $W merge-base --is-ancestor "$1" "$2" }
contains() { git -C $W merge-base --is-ancestor "$1" "$2" }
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
t "args: no args, single branch, unknown option, duplicates" '
	run; expect_rc 1
	run main; expect_rc 1; expect_out "single branch needs --embargoed"
	run -x a b; expect_rc 1; expect_out "Unknown option"
	run a a; expect_rc 1; expect_out "more than once"
'

t "plain chain merges across worktrees (target in another worktree)" '
	git -C $W worktree add -q $R/wt-main main
	commit_on $W 7.0.x fix.txt
	run 7.0.x main; expect_rc 0
	expect_out "Merging .7.0.x. -> .main. \(dir: $R/wt-main\)"
	contains 7.0.x main
	[[ $(branch_of $R/wt-main) == main ]]
	expect_out "git push --atomic oss"
'

t "no worktree for target: switches, then restores the original branch" '
	commit_on $W 7.0.x fix.txt
	run 7.0.x main; expect_rc 0
	contains 7.0.x main
	[[ $(branch_of $W) == 7.0.x ]]
	expect_out "Restored .7.0.x."
'

t "validation reports every problem together (dirty, untracked, missing)" '
	git -C $W worktree add -q $R/wt-main main
	echo x >> $R/wt-main/f
	echo y > $W/untracked.txt
	run 7.0.x main nope; expect_rc 1
	expect_out "3 problem"
	expect_out "main: working tree not clean"
	expect_out "7.0.x: working tree not clean"
	expect_out "nope: branch does not exist locally"
'

t "validation: missing upstream" '
	git -C $W branch nofollow main
	run 7.0.x nofollow; expect_rc 1
	expect_out "nofollow: no upstream"
	expect_out "set-upstream-to"
'

t "validation: in-progress merge fails" '
	commit_on $W main f
	commit_on $W 7.0.x f
	git -C $W merge main > /dev/null 2>&1 || true
	run 7.0.x main; expect_rc 1
	expect_out "merge is in progress"
'

t "behind fails" '
	commit_on $S main up.txt; git -C $S push -q oss main
	commit_on $W 7.0.x fix.txt
	run 7.0.x main; expect_rc 1; expect_out "main: behind oss/main by 1"
'

t "refs are not fetched or pulled" '
	commit_on $S main up.txt; git -C $S push -q oss main
	commit_on $W 7.0.x fix.txt
	NOFETCH=1 run -n 7.0.x main; expect_rc 0
	reject_out "Fetching"
	run 7.0.x main; expect_rc 1; expect_out "main: behind oss/main by 1"
	run --pull 7.0.x main; expect_rc 1; expect_out "Unknown option"
	not_contains 7.0.x main
'

t "diverged fails" '
	commit_on $S main up.txt; git -C $S push -q oss main
	commit_on $W main local.txt
	git -C $W checkout -q 7.0.x
	run 7.0.x main; expect_rc 1
	expect_out "main: diverged from oss/main \(1 ahead, 1 behind\)"
'

t "ahead: first branch ok, other branch fails, --allow-ahead allows it" '
	commit_on $W main extra.txt
	commit_on $W 7.0.x fix.txt
	run 7.0.x main; expect_rc 1; expect_out "main: ahead of oss/main by 1"
	run --allow-ahead 7.0.x main; expect_rc 0
	contains 7.0.x main
'

t "up to date: one-liner, also on a dry run" '
	run 7.0.x main; expect_rc 0
	[[ "$out" == *"Everything is up to date, nothing to merge."* ]]
	reject_out "Merging"
	run -n 7.0.x main; expect_rc 0
	expect_out "Everything is up to date, nothing to merge."
'

t "dry run changes nothing and exits 0" '
	commit_on $W 7.0.x fix.txt
	local before=$(git -C $W for-each-ref --format="%(refname) %(objectname)")
	run -n 7.0.x main; expect_rc 0
	expect_out "would merge"
	expect_out "Dry run: nothing was changed"
	[[ "$before" == "$(git -C $W for-each-ref --format="%(refname) %(objectname)")" ]]
	[[ $(branch_of $W) == 7.0.x ]]
'

t "embargoed: 2 generations give the 7 hops of the tutorial" '
	commit_on $W 7.0.x fix.txt
	run -n -e 7.0.x main; expect_rc 0
	expect_out "\(7\) embargoed/active/7.0.x -> embargoed/active/main"
	expect_out "\(2\) 7.0.x +-> embargoed/frozen/7.0.x +down"
	expect_out "\(4\) embargoed/frozen/7.0.x +-> embargoed/frozen/main +across"
	reject_out "\(8\)"
'

t "embargoed: a single generation is allowed" '
	commit_on $W main fix.txt
	run -n -e main; expect_rc 0
	expect_out "main +-> embargoed/frozen/main +down"
	expect_out "embargoed/frozen/main +-> embargoed/active/main +down"
	reject_out "\(3\)"
'

t "embargoed: merges real changes everywhere, prints one push per remote" '
	commit_on $W 7.0.x fix.txt
	run -e 7.0.x main; expect_rc 0
	for b in main embargoed/frozen/7.0.x embargoed/frozen/main embargoed/active/7.0.x embargoed/active/main; do
		has_file $b fix.txt || { echo "    $b lacks fix.txt"; return 1 }
	done
	expect_out "git push --atomic oss"
	expect_out "git push --atomic commercial"
'

t "ours: across hops carry nothing, subject is merge(ours): <original subject>" '
	commit_on $W 7.0.x deps.txt
	run -o 7.0.x main; expect_rc 0
	contains 7.0.x main
	lacks_file main deps.txt
	[[ "$(git -C $W log -1 --format=%s main)" == "merge(ours): change deps.txt on 7.0.x" ]]
	[[ $(git -C $W rev-list --parents -1 main | wc -w) -eq 3 ]]
'

t "ours + embargoed: ours across, real merges down" '
	commit_on $W 7.0.x deps.txt
	run -o -e 7.0.x main; expect_rc 0
	lacks_file main deps.txt
	has_file embargoed/frozen/7.0.x deps.txt
	has_file embargoed/active/7.0.x deps.txt
	lacks_file embargoed/frozen/main deps.txt
	lacks_file embargoed/active/main deps.txt
	contains embargoed/frozen/7.0.x embargoed/active/main
	contains embargoed/active/7.0.x embargoed/active/main
	[[ "$(git -C $W log -1 --format=%s embargoed/active/main)" == "merge(ours): change deps.txt on 7.0.x" ]]
'

t "embargoed: every merge subject carries the original subject" '
	commit_on $W 7.0.x fix.txt
	commit_on $W embargoed/frozen/7.0.x own.txt
	commit_on $W embargoed/active/7.0.x own2.txt
	run --allow-ahead -o -e 7.0.x main; expect_rc 0
	[[ "$(git -C $W log -1 --format=%s embargoed/frozen/7.0.x)" == "merge: change fix.txt on 7.0.x" ]]
	[[ "$(git -C $W log -1 --format=%s embargoed/active/7.0.x)" == "merge: change fix.txt on 7.0.x" ]]
	[[ "$(git -C $W log -1 --format=%s embargoed/frozen/main)" == "merge(ours): change fix.txt on 7.0.x" ]]
'

# ---- signing and merge subjects ----
t "signing: merge commits are signed and have Signed-off-by" '
	commit_on $W main other.txt
	commit_on $W 7.0.x fix.txt
	run --allow-ahead 7.0.x main; expect_rc 0
	[[ $(git -C $W rev-list --parents -1 main | wc -w) -eq 3 ]]
	git -C $W cat-file commit main | grep -q "^gpgsig"
	git -C $W log -1 --format=%B main | grep -q "^Signed-off-by: t <t@t>$"
	[[ "$(git -C $W log -1 --format=%s main)" == "merge: change fix.txt on 7.0.x" ]]
	reject_out "Unsigned commits"
'

t "signing: --ours and embargoed merges are signed too" '
	commit_on $W 7.0.x deps.txt
	local g
	for g in embargoed/frozen/7.0.x embargoed/active/7.0.x embargoed/frozen/main embargoed/active/main; do commit_on $W $g own-${g//\//-}.txt; done
	run --allow-ahead -o -e 7.0.x main; expect_rc 0
	local b
	for b in main embargoed/frozen/7.0.x embargoed/active/7.0.x; do
		git -C $W cat-file commit $b | grep -q "^gpgsig" || { echo "    $b is not signed"; return 1 }
		git -C $W log -1 --format=%B $b | grep -q "^Signed-off-by: t <t@t>$" || { echo "    $b has no Signed-off-by"; return 1 }
	done
'

t "signing: when signing fails the merge is committed unsigned, warned and listed" '
	commit_on $W main other.txt
	commit_on $W 7.0.x fix.txt
	git -C $W config user.signingkey $R/no-such-key
	run --allow-ahead 7.0.x main; expect_rc 0
	expect_out "Warning: could not sign the merge into main, committed unsigned."
	expect_out "Unsigned commits:"
	expect_out "main  [0-9a-f]{7}  merge: change fix.txt on 7.0.x"
	expect_out "Do not push these. Fix signing, then redo the run."
	! git -C $W cat-file commit main | grep -q "^gpgsig"
	git -C $W log -1 --format=%B main | grep -q "^Signed-off-by: t <t@t>$"
'

t "signing: a fast-forward creates no commit" '
	commit_on $W 7.0.x fix.txt
	run 7.0.x main; expect_rc 0
	[[ $(git -C $W rev-parse main) == $(git -C $W rev-parse 7.0.x) ]]
	[[ $(git -C $W rev-list --parents -1 main | wc -w) -eq 2 ]]
'

t "message: more than one commit needs -m, and nothing is merged without it" '
	commit_on $W main other.txt
	commit_on $W 7.0.x a.txt
	commit_on $W 7.0.x b.txt
	local before=$(git -C $W rev-parse main)
	run --allow-ahead 7.0.x main; expect_rc 1
	expect_out "Nothing was merged"
	expect_out "7.0.x brings 2 commits into main, a message is required"
	[[ $(git -C $W rev-parse main) == $before ]]
	run --allow-ahead --dry-run 7.0.x main; expect_rc 1
	expect_out "a message is required"
'

t "message: -m is the subject of every merge, with the merge: and merge(ours): prefixes" '
	commit_on $W 7.0.x a.txt
	commit_on $W 7.0.x b.txt
	commit_on $W main other.txt
	local g
	for g in embargoed/frozen/7.0.x embargoed/active/7.0.x embargoed/frozen/main embargoed/active/main; do commit_on $W $g own-${g//\//-}.txt; done
	run --allow-ahead -m "Fix the things" -e 7.0.x main; expect_rc 0
	[[ "$(git -C $W log -1 --format=%s main)" == "merge: Fix the things" ]]
	[[ "$(git -C $W log -1 --format=%s embargoed/frozen/7.0.x)" == "merge: Fix the things" ]]
	[[ "$(git -C $W log -1 --format=%s embargoed/active/main)" == "merge: Fix the things" ]]
'

t "message: -m on --ours hops and overriding a single commit" '
	commit_on $W 7.0.x deps.txt
	run --ours --message "Our subject" 7.0.x main; expect_rc 0
	[[ "$(git -C $W log -1 --format=%s main)" == "merge(ours): Our subject" ]]
'

t "message: -m needs a value" '
	run -m; expect_rc 1; expect_out "needs a MESSAGE"
'

t "message: a subject that is already prefixed is not prefixed twice" '
	git -C $W checkout -q 7.0.x
	echo n > $W/n; git -C $W add n; git -C $W commit -qm "merge: Already prefixed"
	commit_on $W main other.txt
	run --allow-ahead 7.0.x main; expect_rc 0
	[[ "$(git -C $W log -1 --format=%s main)" == "merge: Already prefixed" ]]
'

# A commit with a body on a branch (the subject is "change <file> on <branch>")
commit_body() {
	git -C $1 checkout -q $2
	echo "$2 $RANDOM" >> $1/$3
	git -C $1 add $3
	git -C $1 commit -qm "change $3 on $2" -m "$4"
}

t "fixes: the Fixes line of the commit is the body of the merge, as written" '
	commit_body $W 7.0.x fix.txt "Fixes cve-2026-1234"
	commit_on $W main other.txt
	run --allow-ahead 7.0.x main; expect_rc 0
	[[ "$(git -C $W log -1 --format=%s main)" == "merge: change fix.txt on 7.0.x" ]]
	[[ "$(git -C $W log -1 --format=%b main | sed -n 1p)" == "Fixes cve-2026-1234" ]]
'

t "fixes: the case of the line is kept, and a CVE named twice is carried once" '
	commit_body $W 7.0.x a.txt "FIXES CVE-2026-1111"
	commit_body $W 7.0.x b.txt "Fixes cve-2026-1111
Fixes CVE-2026-2222"
	commit_on $W main other.txt
	run --allow-ahead -m "Fix the things" 7.0.x main; expect_rc 0
	[[ "$(git -C $W log -1 --format=%s main)" == "merge: Fix the things" ]]
	[[ "$(git -C $W log -1 --format=%b main | sed -n 1p)" == "FIXES CVE-2026-1111" ]]
	[[ "$(git -C $W log -1 --format=%b main | sed -n 2p)" == "Fixes CVE-2026-2222" ]]
	[[ "$(git -C $W log -1 --format=%B main | grep -ci "fixes cve")" == 2 ]]
'

t "fixes: a CVE that the subject names is not repeated in the body" '
	git -C $W checkout -q 7.0.x
	echo n > $W/n; git -C $W add n; git -C $W commit -qm "Fixes CVE-2026-3333" -m "Fixes CVE-2026-3333"
	commit_on $W main other.txt
	run --allow-ahead 7.0.x main; expect_rc 0
	[[ "$(git -C $W log -1 --format=%s main)" == "merge: Fixes CVE-2026-3333" ]]
	[[ "$(git -C $W log -1 --format=%b main | grep -ci "fixes cve")" == 0 ]]
'

t "fixes: no Fixes line, no body" '
	commit_on $W 7.0.x fix.txt
	commit_on $W main other.txt
	run --allow-ahead 7.0.x main; expect_rc 0
	[[ "$(git -C $W log -1 --format=%b main | grep -vc "^\(Signed-off-by:.*\)\?$")" == 0 ]]
'

t "fixes: --no-fixes leaves the body out" '
	commit_body $W 7.0.x fix.txt "Fixes cve-2026-1234"
	commit_on $W main other.txt
	run --allow-ahead --no-fixes 7.0.x main; expect_rc 0
	[[ "$(git -C $W log -1 --format=%b main | grep -ci "fixes cve")" == 0 ]]
'

t "fixes: an --ours hop carries nothing, so it has no body" '
	commit_body $W 7.0.x deps.txt "Fixes cve-2026-1234"
	run --ours 7.0.x main; expect_rc 0
	[[ "$(git -C $W log -1 --format=%s main)" == "merge(ours): change deps.txt on 7.0.x" ]]
	[[ "$(git -C $W log -1 --format=%b main | grep -ci "fixes cve")" == 0 ]]
'

# A conflict stops at the prompt; resolve it from "another terminal" and press Enter.
t "conflict: prompt appears and resume works" '
	commit_on $W main f
	git -C $W push -q oss main
	commit_on $W 7.0.x f
	# The stdin side waits for the conflict, resolves it, then presses Enter.
	set +e
	out=$( ( for i in {1..150}; do git -C $W rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1 && break; sleep 0.2; done
		git -C $W add -A; git -C $W commit -q --no-edit; sleep 1; echo; sleep 5 ) | script -q /dev/null zsh -c "cd $W && $SCRIPT --allow-ahead 7.0.x main" 2>&1 )
	set -e
	expect_out "Merge conflict merging"
	expect_out "Merge conflict resolved"
	expect_out "Done!"
'

# ---------------------------------------------------------------------------
# --feature is a selector: nothing is created or switched
# Feature branches of 7.0.x and main for bug1, checked out in $W and $R/wt-main
mkfeat() {
	git -C $W branch -q feature/7.0.x/bug1 7.0.x
	git -C $W branch -q feature/main/bug1 main
	git -C $W switch -q feature/7.0.x/bug1
	git -C $W worktree add -q $R/wt-main feature/main/bug1
}

t "feature: merges the feature branches in their worktrees, the real branches stay, nothing is pushed or printed to push" '
	mkfeat
	commit_on $W feature/7.0.x/bug1 fix.txt
	commit_on $R/wt-main feature/main/bug1 extra.txt
	local m=$(git -C $W rev-parse main) b=$(git -C $W rev-parse 7.0.x)
	run --feature bug1 7.0.x main; expect_rc 0
	has_file feature/main/bug1 fix.txt
	lacks_file main fix.txt
	[[ $(git -C $W rev-parse main) == $m && $(git -C $W rev-parse 7.0.x) == $b ]]
	[[ "$(git -C $W log -1 --format=%s feature/main/bug1)" == "merge: change fix.txt on feature/7.0.x/bug1" ]]
	reject_out "git push"
	reject_out "upstream"
	[[ $(branch_of $W) == feature/7.0.x/bug1 && $(branch_of $R/wt-main) == feature/main/bug1 ]]
'

t "feature: dry run prints the plan and changes nothing" '
	mkfeat
	commit_on $W feature/7.0.x/bug1 fix.txt
	commit_on $R/wt-main feature/main/bug1 extra.txt
	local m=$(git -C $W rev-parse feature/main/bug1)
	run -n --feature bug1 7.0.x main; expect_rc 0
	expect_out "feature/7.0.x/bug1 -> feature/main/bug1"
	[[ $(git -C $W rev-parse feature/main/bug1) == $m ]]
'

t "feature: missing branches, branches not checked out and mixed state are reported together" '
	git -C $W branch -q feature/7.0.x/bug1 7.0.x
	git -C $W branch -q feature/main/bug1 main
	git -C $W switch -q feature/7.0.x/bug1
	git -C $W branch -q feature/7.1.x/bug1 main
	run --feature bug1 7.0.x 7.1.x main; expect_rc 1
	expect_out "feature/7.1.x/bug1: not checked out in any worktree"
	expect_out "feature/main/bug1: not checked out in any worktree"
	expect_out "Nothing was merged"
	git -C $W branch -q -D feature/7.1.x/bug1
	run --feature bug1 7.0.x 7.1.x main; expect_rc 1
	expect_out "feature/7.1.x/bug1: branch does not exist"
	expect_out "gbbfs -c"
	git -C $W worktree add -q $R/wt-main main
	run --feature bug1 7.0.x main; expect_rc 1
	expect_out "wt-main is on main, expected feature/main/bug1"
'

t "feature: without --feature a worktree on a feature branch of the chain is a problem" '
	git -C $W branch -q feature/7.0.x/bug1 7.0.x
	git -C $W switch -q feature/7.0.x/bug1
	run 7.0.x main; expect_rc 1
	expect_out "is on feature/7.0.x/bug1, expected 7.0.x"
	expect_out "gbbfs --back"
'

t "feature: --force and --fork-remote are gone" '
	run --feature bug1 --force 7.0.x main; expect_rc 1; expect_out "Unknown option"
	run --feature bug1 --fork-remote fork 7.0.x main; expect_rc 1; expect_out "Unknown option"
'

t "feature: embargoed feature branches are embargoed/<role>/feature/<generation>/FEATURE" '
	git -C $W branch -q embargoed/active/feature/7.0.x/bug1 embargoed/active/7.0.x
	git -C $W branch -q embargoed/active/feature/main/bug1 embargoed/active/main
	git -C $W switch -q embargoed/active/feature/7.0.x/bug1
	git -C $W worktree add -q $R/wt-main embargoed/active/feature/main/bug1
	commit_on $W embargoed/active/feature/7.0.x/bug1 fix.txt
	commit_on $R/wt-main embargoed/active/feature/main/bug1 extra.txt
	run --feature bug1 embargoed/active/7.0.x embargoed/active/main; expect_rc 0
	has_file embargoed/active/feature/main/bug1 fix.txt
'

# ---------------------------------------------------------------------------
# lts flows (gbbmfa) and the cherry-pick (+)
# fake spring-versions: lts 6.3.x 6.4.x (branches embargoed/lts/*), OSS 7.0.x main
lts_on() { git -C $W checkout -q embargoed/lts/$1 }

t "gbbmfa: on an lts branch it merges through the lts branches only" '
	commit_on $W embargoed/lts/6.3.x fix.txt
	run_a; expect_rc 0
	has_file embargoed/lts/6.4.x fix.txt
	lacks_file 7.0.x fix.txt
	lacks_file embargoed/active/7.0.x fix.txt
'

t "gbbmfa: the newest lts branch alone has nothing to merge through" '
	lts_on 6.4.x
	run_a; expect_rc 1
	expect_out "newest lts branch"
	expect_out "--to-oss"
'

t "gbbmfa: --to-oss merges the lts branches, picks onto the oldest OSS branch, then merges forward" '
	commit_on $W embargoed/lts/6.3.x fix.txt
	run_a --to-oss; expect_rc 0
	expect_out "cherry-pick"
	local b
	for b in embargoed/lts/6.4.x 7.0.x main embargoed/frozen/7.0.x embargoed/active/main; do has_file $b fix.txt; done
	[[ "$(git -C $W log -1 --format=%s 7.0.x)" == "change fix.txt on embargoed/lts/6.3.x" ]]
	git -C $W cat-file commit 7.0.x | grep -q "^gpgsig"
	git -C $W log -1 --format=%B 7.0.x | grep -q "^Signed-off-by:"
	[[ $(branch_of $W) == embargoed/lts/6.3.x ]]
	[[ ! -e $W/.git/gbbmf-state ]]
'

t "gbbmfa: --to-oss with a merge that has its own changes picks the merged result (-m 1)" '
	commit_on $W embargoed/lts/6.4.x own.txt
	commit_on $W embargoed/lts/6.3.x fix.txt
	run_a --allow-ahead --to-oss; expect_rc 0
	has_file embargoed/lts/6.4.x own.txt
	has_file 7.0.x fix.txt
	lacks_file 7.0.x own.txt
'

t "gbbmfa: --to-active-embargoed picks onto the oldest active branch and stays on the active branches" '
	commit_on $W embargoed/lts/6.3.x fix.txt
	run_a --to-active-embargoed; expect_rc 0
	local b
	for b in embargoed/lts/6.4.x embargoed/active/7.0.x embargoed/active/main; do has_file $b fix.txt; done
	for b in 7.0.x main embargoed/frozen/7.0.x embargoed/frozen/main; do lacks_file $b fix.txt; done
	[[ "$(git -C $W log -1 --format=%s embargoed/active/7.0.x)" == "change fix.txt on embargoed/lts/6.3.x" ]]
'

t "gbbmfa: on an active branch it merges through the active branches only" '
	commit_on $W embargoed/active/7.0.x fix.txt
	run_a; expect_rc 0
	has_file embargoed/active/main fix.txt
	lacks_file main fix.txt
'

t "gbbmfa: the flags cannot be combined and need an lts start" '
	run_a --to-oss --to-active-embargoed; expect_rc 1
	expect_out "cannot be used together"
	run_a --to-oss; expect_rc 1
	expect_out "start from an lts branch"
	run_a --start 7.0.x --to-active-embargoed; expect_rc 1
	run_a --start nope; expect_rc 1; expect_out "is not one of the branches"
'

t "gbbmfa: --start overrides the current branch" '
	commit_on $W embargoed/lts/6.3.x fix.txt
	git -C $W checkout -q main
	run_a --start embargoed/lts/6.3.x -n; expect_rc 0
	expect_out "embargoed/lts/6.3.x -> embargoed/lts/6.4.x"
'

t "gbbmfa: the cherry-pick stops when the last lts merge brought in more than the original commits" '
	git -C $W branch -q embargoed/lts/6.5.x embargoed/lts/6.4.x
	git -C $W branch -q --set-upstream-to=commercial/embargoed/lts/6.4.x embargoed/lts/6.5.x
	commit_on $W embargoed/lts/6.5.x own5.txt
	commit_on $W embargoed/lts/6.4.x own.txt
	commit_on $W embargoed/lts/6.3.x fix.txt
	LTS="6.3.x 6.4.x 6.5.x" run_a --allow-ahead --to-oss; expect_rc 1
	expect_out "brought in more than the original commit"
	expect_out "extra:"
	lacks_file 7.0.x fix.txt
	[[ -e $W/.git/gbbmf-state ]]
'

t "gbbmf: + needs both chains, one +, and is not allowed with --ours" '
	run + 7.0.x main; expect_rc 1; expect_out "needs branches before and after"
	run embargoed/lts/6.3.x + ; expect_rc 1; expect_out "needs branches before and after"
	run a + b + c d; expect_rc 1; expect_out "Only one"
	run --ours embargoed/lts/6.3.x + 7.0.x main; expect_rc 1; expect_out "--ours cannot be used with a cherry-pick"
'

t "gbbmf: --pre-commit runs before the cherry-pick commit too" '
	commit_on $W embargoed/lts/6.3.x fix.txt
	run --pre-commit "echo x >> $R/ran; echo g > gen.txt" embargoed/lts/6.3.x embargoed/lts/6.4.x + --embargoed 7.0.x main; expect_rc 0
	has_file 7.0.x gen.txt
	has_file 7.0.x fix.txt
'

t "gbbmfa: -m is passed on to the merges" '
	commit_on $W main other.txt
	commit_on $W 7.0.x fix.txt
	run_a --allow-ahead -m "Fix it"; expect_rc 0
	[[ "$(git -C $W log -1 --format=%s main)" == "merge: Fix it" ]]
'

# ---------------------------------------------------------------------------
# --pre-commit and --continue
# Runs the script with a terminal (script) and sends KEYS (a line) once the merge is waiting.
# Sets out and rc.
run_tty() {
	local keys=$1; shift
	set +e
	out=$( ( for i in {1..150}; do git -C $W rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1 && break; sleep 0.2; done
		sleep 1.5; echo "$keys"; sleep 4 ) | script -q /dev/null zsh -c "cd $W && $SCRIPT $*" 2>&1 )
	rc=$?
	set -e
	[[ -n "$DEBUG" ]] && print -r -- "$out" | sed "s/^/    | /"
	return 0
}
state_file() { print -r -- $W/.git/gbbmf-state }

t "pre-commit: not with --dry-run, --continue takes no arguments, nothing to continue" '
	run --pre-commit true --dry-run 7.0.x main; expect_rc 1
	expect_out "--pre-commit cannot be used with --dry-run"
	run --continue 7.0.x; expect_rc 1; expect_out "--continue takes no other arguments"
	run --continue; expect_rc 1; expect_out "no merge forward to continue"
	run --pre-commit; expect_rc 1; expect_out "needs a COMMAND"
'

t "pre-commit: runs in the merge, its changes are added and signed, state is removed" '
	commit_on $W main other.txt
	commit_on $W 7.0.x fix.txt
	run --allow-ahead --pre-commit "echo generated > gen.txt" 7.0.x main; expect_rc 0
	expect_out "pre-commit: echo generated"
	has_file main gen.txt
	has_file main fix.txt
	[[ "$(git -C $W log -1 --format=%s main)" == "merge: change fix.txt on 7.0.x" ]]
	git -C $W cat-file commit main | grep -q "^gpgsig"
	git -C $W log -1 --format=%B main | grep -q "^Signed-off-by:"
	[[ -z "$(git -C $W status --porcelain)" ]]
	[[ ! -e $(state_file) ]]
'

t "pre-commit: ignored files stay ignored" '
	commit_on $W main other.txt
	echo "*.log" > $W/.gitignore; git -C $W add .gitignore; git -C $W commit -qm ignore
	git -C $W push -q oss main
	commit_on $W 7.0.x fix.txt
	run --allow-ahead --pre-commit "touch build.log; echo g > gen.txt" 7.0.x main; expect_rc 0
	has_file main gen.txt
	lacks_file main build.log
'

t "pre-commit: not run for a fast-forward" '
	commit_on $W 7.0.x fix.txt
	run --pre-commit "touch $R/ran" 7.0.x main; expect_rc 0
	[[ ! -e $R/ran ]]
	contains 7.0.x main
'

t "pre-commit: runs for every merged branch" '
	commit_on $W main other.txt
	git -C $W push -q oss main
	commit_on $W embargoed/active/main other2.txt
	commit_on $W 7.0.x fix.txt
	run --allow-ahead --pre-commit "echo x >> $R/ran" 7.0.x main embargoed/active/main; expect_rc 0
	[[ $(wc -l < $R/ran) -eq 2 ]]
'

t "pre-commit: a failure waits, Enter commits what is there" '
	commit_on $W main other.txt
	commit_on $W 7.0.x fix.txt
	run_tty "" --allow-ahead --pre-commit "\"echo partial > gen.txt; exit 3\"" 7.0.x main
	expect_out "The pre-commit command failed \(exit 3\) for main"
	expect_out "Open another console"
	expect_out "Done!"
	has_file main gen.txt
	[[ ! -e $(state_file) ]]
'

t "pre-commit: abort leaves the merge in progress, --continue runs the command again" '
	commit_on $W main other.txt
	commit_on $W 7.0.x fix.txt
	run_tty a --allow-ahead --pre-commit "\"test -f $R/ok && echo fixed > gen.txt\"" 7.0.x main
	expect_out "The pre-commit command failed"
	expect_out "Aborted. The merge into main is still in progress"
	expect_out "To finish: gbbmf --continue"
	[[ $rc -ne 0 ]]
	git -C $W rev-parse -q --verify MERGE_HEAD > /dev/null
	[[ -e $(state_file) ]]
	run 7.0.x main; expect_rc 1; expect_out "an unfinished merge forward is saved"
	touch $R/ok
	run --continue; expect_rc 0
	expect_out "in progress"
	has_file main gen.txt
	[[ ! -e $(state_file) ]]
	! git -C $W rev-parse -q --verify MERGE_HEAD
'

t "continue: a merge committed by hand is skipped, the rest of the chain goes on" '
	commit_on $W main other.txt
	git -C $W push -q oss main
	commit_on $W embargoed/active/main other2.txt
	commit_on $W 7.0.x fix.txt
	run_tty a --allow-ahead --pre-commit "\"test -f $R/ok\"" 7.0.x main embargoed/active/main
	[[ $rc -ne 0 ]]
	git -C $W add -A; git -C $W commit -q -s -m "by hand"
	git -C $W checkout -q 7.0.x
	touch $R/ok
	run --continue; expect_rc 0
	expect_out "already has"
	has_file embargoed/active/main fix.txt
	[[ ! -e $(state_file) ]]
'

echo ""
echo "passed: $pass, failed: $fail"
[[ $fail -eq 0 ]]
