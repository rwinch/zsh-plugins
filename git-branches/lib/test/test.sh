#!/bin/zsh
# Tests for lib/gbb-names.zsh and the "a" wrappers of fetch, pull, push and
# reset-to-upstream. spring-versions and the git-branches-* commands are stubs
# that print what they were given, so nothing needs a git repository.
#
# Usage: test/test.sh [name-filter]

LIB="${0:A:h:h}/gbb-names.zsh"
GB="${0:A:h:h:h}"
FILTER="$1"
pass=0
fail=0
out=""
rc=0

# never use the signing or other settings of the user running the tests
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

# $R root. $R/bin has the stubs, put first on the PATH.
setup() {
	R=$(mktemp -d); R=${R:A}
	mkdir $R/bin
	cat > $R/bin/spring-versions <<'EOF'
#!/bin/zsh
# prints the branches of --type oss (7.0.x 7.1.x main) or commercial (6.3.x 6.4.x)
case "$*" in
	*"--type oss"*) echo "7.0.x 7.1.x main" ;;
	*"--type commercial"*) echo "${SV_COMMERCIAL-6.3.x 6.4.x}" ;;
	*) exit 1 ;;
esac
EOF
	local c
	for c in fetch pull push reset-to-upstream; do
		cat > $R/bin/git-branches-$c <<'EOF'
#!/bin/zsh
print -r -- "$0:t $*"
EOF
	done
	chmod +x $R/bin/*
}

# run CODE: runs zsh code with the stubs first on the PATH, sets out and rc
run() {
	out=$(cd $R && STUBS=$R/bin PATH=$R/bin:$PATH zsh -c "src() { source \$1; PATH=\$STUBS:\$PATH }; $1" 2>&1)
	rc=$?
	[[ -n $DEBUG ]] && print -r -- "$out"
	return 0
}

expect_rc() { [[ $rc -eq $1 ]] || { echo "expected rc $1, got $rc: $out"; return 1 }; }
expect_out() { print -r -- "$out" | grep -qE -- "$1" || { echo "output does not match '$1': $out"; return 1 }; }
reject_out() { print -r -- "$out" | grep -qE -- "$1" && { echo "output matches '$1': $out"; return 1 }; return 0 }

t() {
	local name=$1 body=$2
	[[ -n $FILTER && $name != *$FILTER* ]] && return
	setup
	if ( set -e; eval "$body" ) > /tmp/gbb-lib-test.$$ 2>&1; then
		echo "ok   $name"; (( pass++ ))
	else
		echo "FAIL $name"; sed 's/^/     /' /tmp/gbb-lib-test.$$; (( fail++ ))
	fi
	rm -f /tmp/gbb-lib-test.$$
	rm -rf $R
}

ALL='embargoed/lts/6.3.x embargoed/lts/6.4.x 7.0.x 7.1.x main embargoed/frozen/7.0.x embargoed/frozen/7.1.x embargoed/frozen/main embargoed/active/7.0.x embargoed/active/7.1.x embargoed/active/main'

# ---- gbb_branch_set ----
t "branch set: lts, oss, frozen, active in plan order" '
	run "source $LIB; gbb_branch_set | tr \"\\n\" \" \""
	expect_rc 0
	[[ "$out" == "$ALL " ]] || { echo "got: $out"; false }
'
t "branch set: no lts generations" '
	SV_COMMERCIAL="" run "source $LIB; gbb_branch_set | tr \"\\n\" \" \""
	expect_rc 0
	reject_out "lts"
'
t "branch set: --start is inclusive (oss branch)" '
	run "source $LIB; gbb_branch_set --start 7.1.x | tr \"\\n\" \" \""
	expect_out "^7.1.x main embargoed/frozen/7.0.x"
	reject_out "lts"
	reject_out "^7.0.x"
'
t "branch set: --start with an lts branch" '
	run "source $LIB; gbb_branch_set --start embargoed/lts/6.4.x | tr \"\\n\" \" \""
	expect_out "^embargoed/lts/6.4.x 7.0.x"
	reject_out "6.3.x"
'
t "branch set: --start with an embargoed branch" '
	run "source $LIB; gbb_branch_set --start embargoed/active/7.1.x | tr \"\\n\" \" \""
	[[ "$out" == "embargoed/active/7.1.x embargoed/active/main " ]] || { echo "got: $out"; false }
'
t "branch set: --start=BRANCH form" '
	run "source $LIB; gbb_branch_set --start=main | head -1"
	[[ "$out" == main ]] || { echo "got: $out"; false }
'
t "branch set: --start of an unknown branch is an error" '
	run "source $LIB; gbb_branch_set --start 5.0.x"
	expect_rc 1
	expect_out "--start .5.0.x. is not one of the branches"
'
t "branch set: a failing spring-versions fails" '
	printf "#!/bin/zsh\nexit 3\n" > $R/bin/spring-versions
	run "source $LIB; gbb_branch_set"
	expect_rc 1
'

# ---- wildcards ----
# a repository with these local branches in $R/repo
mkrepo() {
	git init -q -b main $R/repo
	git -C $R/repo -c user.name=t -c user.email=t@t commit -q --allow-empty -m base
	local b
	for b in 7.0.x 7.1.x embargoed/lts/6.4.x embargoed/active/7.0.x embargoed/active/main embargoed/active/feature/main/bug1 feature/main/bug1; do
		git -C $R/repo branch $b
	done
}

t "glob: has_glob" '
	run "source $LIB; gbb_has_glob a b; echo \$?; gbb_has_glob a \"b*\"; echo \$?; gbb_has_glob \"7.?.x\"; echo \$?; gbb_has_glob \"[ab]\"; echo \$?"
	[[ "$out" == "1
0
0
0" ]] || { echo "got: $out"; false }
'
t "glob: expands against local branches, * matches /" '
	mkrepo
	run "source $LIB; cd $R/repo; gbb_expand_branches \"embargoed/active/*\" && print -r -- \$reply"
	[[ "$out" == "embargoed/active/feature/main/bug1 embargoed/active/main embargoed/active/7.0.x" ]] || [[ "$out" == "embargoed/active/7.0.x embargoed/active/feature/main/bug1 embargoed/active/main" ]] || { echo "got: $out"; false }
'
t "glob: names stay in place, matches are not repeated" '
	mkrepo
	run "source $LIB; cd $R/repo; gbb_expand_branches main \"7.?.x\" 7.0.x gone && print -r -- \$reply"
	[[ "$out" == "main 7.0.x 7.1.x gone" ]] || { echo "got: $out"; false }
'
t "glob: no match is an error" '
	mkrepo
	run "source $LIB; cd $R/repo; gbb_expand_branches main \"nothing/*\""
	expect_rc 1
	expect_out "matches no local branch"
'
t "glob: character classes" '
	mkrepo
	run "source $LIB; cd $R/repo; gbb_expand_branches \"7.[01].x\" && print -r -- \$reply"
	[[ "$out" == "7.0.x 7.1.x" ]] || { echo "got: $out"; false }
'

# ---- feature branch names ----
t "feature name: oss branch" '
	run "source $LIB; gbb_feature_branch 7.1.x bug1; gbb_feature_branch main bug1"
	[[ "$out" == "feature/7.1.x/bug1
feature/main/bug1" ]] || { echo "got: $out"; false }
'
t "feature name: embargoed branches" '
	run "source $LIB; gbb_feature_branch embargoed/lts/6.4.x bug1; gbb_feature_branch embargoed/frozen/main bug1; gbb_feature_branch embargoed/active/7.0.x bug1"
	[[ "$out" == "embargoed/lts/feature/6.4.x/bug1
embargoed/frozen/feature/main/bug1
embargoed/active/feature/7.0.x/bug1" ]] || { echo "got: $out"; false }
'
t "feature parse: inverse of the name" '
	run "source $LIB; for b in 7.1.x main embargoed/lts/6.4.x embargoed/frozen/main embargoed/active/7.0.x; do gbb_feature_parse \$(gbb_feature_branch \$b bug1) && print -r -- \"\$reply[1] \$reply[2]\"; done"
	[[ "$out" == "7.1.x bug1
main bug1
embargoed/lts/6.4.x bug1
embargoed/frozen/main bug1
embargoed/active/7.0.x bug1" ]] || { echo "got: $out"; false }
'
t "feature parse: not a feature branch" '
	run "source $LIB; for b in main 7.1.x embargoed/lts/6.4.x embargoed/lts/6.4.x/bug1 feature/7.1.x feature/a/b/c embargoed/lts/other/6.4.x/bug1; do gbb_feature_parse \$b && echo \"parsed \$b\"; done; echo done"
	[[ "$out" == done ]] || { echo "got: $out"; false }
'

# ---- the a wrappers ----
t "wrappers: pass the whole branch set and the extra options" '
	run "src $GB/fetch/fetch.plugin.zsh; gbbfa; src $GB/pull/pull.plugin.zsh; gbbpla --dry-run; src $GB/push/push.plugin.zsh; gbbpha -n; src $GB/reset-to-upstream/reset-to-upstream.plugin.zsh; gbbrtua --undo"
	expect_rc 0
	expect_out "^git-branches-fetch $ALL\$"
	expect_out "^git-branches-pull $ALL --dry-run\$"
	expect_out "^git-branches-push $ALL -n\$"
	expect_out "^git-branches-reset-to-upstream $ALL --undo\$"
'
t "wrappers: --start cuts the set" '
	run "src $GB/fetch/fetch.plugin.zsh; gbbfa --start 7.1.x; gbbfa --start=embargoed/active/7.1.x --extra"
	expect_out "^git-branches-fetch 7.1.x main embargoed/frozen/7.0.x"
	expect_out "^git-branches-fetch embargoed/active/7.1.x embargoed/active/main --extra\$"
'
t "wrappers: an unknown --start stops before the command runs" '
	run "src $GB/push/push.plugin.zsh; gbbpha --start nope"
	expect_rc 1
	expect_out "is not one of the branches"
	reject_out "^git-branches-push"
'
t "wrappers: --no-embargoed is gone" '
	run "src $GB/pull/pull.plugin.zsh; gbbpla --no-embargoed"
	expect_out "^git-branches-pull $ALL --no-embargoed\$"
'

echo ""
echo "passed: $pass, failed: $fail"
[[ $fail -eq 0 ]]
