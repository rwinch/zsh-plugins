export PATH=$(dirname $0):${PATH}
source ${0:A:h:h}/lib/gbb-names.zsh

alias gbbcm=git-branches-check-merged

# gbbcm over every branch: the lts branches are checked as a chain, then the OSS branches with --embargoed.
# --start BRANCH leaves out everything before BRANCH. Other options are passed on. The exit code is 1
# when one of the checks fails.
gbbcma() {
	local -a start set lts oss act
	local rc=0 b first
	zparseopts -D -E -- -start:=start
	(( $#start )) && start=(--start ${start[-1]#=})
	set=(${(f)"$(gbb_branch_set $start)"}) || return 1
	for b in $set; do
		case $b in
			embargoed/lts/*) lts+=($b) ;;
			embargoed/active/*) act+=($b) ;;
			embargoed/*) ;;
			*) oss+=($b) ;;
		esac
	done
	if (( $#lts > 1 )); then
		git-branches-check-merged $lts "$@" || rc=1
	fi
	if (( $#oss )); then
		git-branches-check-merged $oss --embargoed "$@" || rc=1
	fi
	if (( ! $#oss && $#act > 1 )); then
		git-branches-check-merged $act "$@" || rc=1
	fi
	return $rc
}
