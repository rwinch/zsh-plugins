export PATH=$(dirname $0):${PATH}
source ${0:A:h:h}/lib/gbb-names.zsh

alias gbbmf=git-branches-merge-forward

# gbbmf with the branches filled in (spring-versions). The start is the current branch (a feature
# branch counts as its base branch), --start BRANCH overrides it. Other options are passed on.
#   on an lts branch: merge forward through the lts branches only
#     --to-oss               then cherry-pick onto the oldest OSS branch and merge forward through
#                            the OSS, frozen and active branches
#     --to-active-embargoed  then cherry-pick onto the oldest active branch and merge forward
#                            through the active branches (a CVE stays embargoed)
#   on an OSS branch: the OSS branches from there, with the frozen and active branches
#   on an active branch: the active branches from there
gbbmfa() {
	local -a to_oss to_active start set lts oss act chain args
	local current base b first
	zparseopts -D -E -- -to-oss=to_oss -to-active-embargoed=to_active -start:=start
	if (( $#to_oss && $#to_active )); then
		print -u2 "Error: --to-oss and --to-active-embargoed cannot be used together"
		return 1
	fi
	set=(${(f)"$(gbb_branch_set)"}) || return 1
	for b in $set; do
		case $b in
			embargoed/lts/*) lts+=($b) ;;
			embargoed/active/*) act+=($b) ;;
			embargoed/*) ;;
			*) oss+=($b) ;;
		esac
	done

	if (( $#start )); then
		first=${start[-1]#=}
	else
		current=$(git branch --show-current 2>/dev/null)
		if gbb_feature_parse $current; then base=$reply[1]; else base=$current; fi
		(( ${set[(Ie)$base]} )) && first=$base
	fi

	if [[ -z $first ]]; then
		if (( $#to_oss || $#to_active )); then
			print -u2 "Error: --to-oss and --to-active-embargoed need an lts branch to start from (use --start)"
			return 1
		fi
		first=$oss[1]
	fi
	if (( ! ${set[(Ie)$first]} )); then
		print -u2 "Error: '$first' is not one of the branches: $set"
		return 1
	fi

	if (( ${lts[(Ie)$first]} )); then
		chain=(${lts[${lts[(Ie)$first]},-1]})
		if (( $#to_oss )); then
			args=($chain + $oss --embargoed)
		elif (( $#to_active )); then
			args=($chain + $act)
		elif (( $#chain < 2 )); then
			print -u2 "Error: $first is the newest lts branch, nothing to merge through. Add --to-oss or --to-active-embargoed"
			return 1
		else
			args=($chain)
		fi
	elif (( $#to_oss || $#to_active )); then
		print -u2 "Error: --to-oss and --to-active-embargoed start from an lts branch, not '$first' (use --start)"
		return 1
	elif (( ${oss[(Ie)$first]} )); then
		args=(${oss[${oss[(Ie)$first]},-1]} --embargoed)
	elif (( ${act[(Ie)$first]} )); then
		args=(${act[${act[(Ie)$first]},-1]})
	else
		print -u2 "Error: cannot merge forward from '$first' (an lts, OSS or active branch is needed)"
		return 1
	fi

	git-branches-merge-forward $args "$@"
}
