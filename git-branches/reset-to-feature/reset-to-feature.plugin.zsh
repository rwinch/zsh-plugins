export PATH=$(dirname $0):${PATH}
source ${0:A:h:h}/lib/gbb-names.zsh

alias gbbrtf=git-branches-reset-to-feature

# gbbrtf for the feature branch NAME of every branch (lts, OSS, frozen and active), for example: gbbrtfa bug1
# Extra options are passed on (gbbrtfa --undo bug1). --start BRANCH leaves out the branches before BRANCH.
gbbrtfa() {
	local -a start start_arg set opts feats
	local out name b a
	zparseopts -D -E -- -start:=start
	(( $#start )) && start_arg=(--start ${start[-1]#=})
	for a in "$@"; do
		if [[ $a == -* ]]; then opts+=("$a"); elif [[ -z $name ]]; then name=$a; else
			print -u2 "gbbrtfa: only one NAME is allowed"; return 1
		fi
	done
	if [[ -z $name ]]; then print -u2 "Usage: gbbrtfa [--start BRANCH] [OPTIONS] NAME"; return 1; fi
	out=$(gbb_branch_set $start_arg) || return 1
	set=(${(f)out})
	for b in $set; do feats+=($(gbb_feature_branch $b $name)); done
	git-branches-reset-to-feature $opts $feats
}
