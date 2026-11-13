# Shared helpers of the git-branches plugins. Sourced, never executed.
#
# gbb_branch_set [--start BRANCH]
#     Prints every branch the "a" commands (gbbfa, gbbpla, ...) work on, one per
#     line, in plan order: the embargoed lts branches (oldest to newest), the OSS
#     branches (oldest to newest), then the embargoed frozen branches and the
#     embargoed active branches, one per OSS generation.
#     --start BRANCH leaves out everything before BRANCH (BRANCH is included).
#     An OSS branch is given by its bare name (7.1.x), the others in full
#     (embargoed/lts/6.4.x).
#
# gbb_feature_branch BASE NAME
#     Prints the feature branch of BASE:
#       feature/<branch>/<name>                       for 7.1.x, main, ...
#       embargoed/<role>/feature/<generation>/<name>  for embargoed/<role>/<generation>
#
# gbb_feature_parse BRANCH
#     Sets the array `reply` to (BASE NAME) when BRANCH is a feature branch (the
#     inverse of gbb_feature_branch) and returns 0, otherwise returns 1.

gbb_branch_set() {
	local start oss lts g role
	local -a oss_branches lts_branches all

	while (( $# )); do
		case $1 in
			--start) start=$2; shift 2 ;;
			--start=*) start=${1#--start=}; shift ;;
			*) print -u2 "gbb_branch_set: unknown argument '$1'"; return 1 ;;
		esac
	done

	oss=$(spring-versions --type oss --field branch --line) || return 1
	lts=$(spring-versions --type commercial --field branch --line) || return 1
	oss_branches=(${=oss})
	lts_branches=(${=lts})

	for g in $lts_branches; do all+=(embargoed/lts/$g); done
	all+=($oss_branches)
	for role in frozen active; do
		for g in $oss_branches; do all+=(embargoed/$role/$g); done
	done

	if [[ -n $start ]]; then
		local idx=${all[(Ie)$start]}
		if (( ! idx )); then
			print -u2 "Error: --start '$start' is not one of the branches: ${all}"
			return 1
		fi
		all=(${all[idx,-1]})
	fi

	print -rl -- $all
}

gbb_feature_branch() {
	local base=$1 name=$2 role gen
	if [[ $base == embargoed/*/* ]]; then
		role=${${base#embargoed/}%%/*}
		gen=${base#embargoed/*/}
		print -r -- "embargoed/$role/feature/$gen/$name"
	else
		print -r -- "feature/$base/$name"
	fi
}

gbb_feature_parse() {
	local b=$1
	local -a p
	p=(${(s:/:)b})
	reply=()
	if [[ $b == feature/*/* && ${#p} -eq 3 ]]; then
		reply=($p[2] $p[3])
	elif [[ $b == embargoed/*/feature/*/* && ${#p} -eq 5 && $p[3] == feature ]]; then
		reply=(embargoed/$p[2]/$p[4] $p[5])
	else
		return 1
	fi
}
