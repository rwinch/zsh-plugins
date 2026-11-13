export PATH=$(dirname $0):${PATH}
source ${0:A:h:h}/lib/gbb-names.zsh

alias gbbpl=git-branches-pull

# gbbpl with every branch filled in (lts, OSS, frozen and active), extra options are passed on
# (--start BRANCH leaves out the branches before BRANCH)
gbbpla() {
	local -a start start_arg set
	local out
	zparseopts -D -E -- -start:=start
	(( $#start )) && start_arg=(--start ${start[-1]#=})
	out=$(gbb_branch_set $start_arg) || return 1
	set=(${(f)out})
	git-branches-pull $set "$@"
}
