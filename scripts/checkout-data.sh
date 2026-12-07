#!/usr/bin/env bash
set -euo pipefail

data_dir=${1:-data}
branch=${DATA_BRANCH:-data}
remote=${REMOTE:-origin}

if git ls-remote --exit-code --heads "$remote" "$branch" >/dev/null; then
	git fetch -q --depth=1 "$remote" "$branch"
	git worktree add -q --detach "$data_dir" FETCH_HEAD
	echo "checked out $branch at $(git -C "$data_dir" rev-parse --short HEAD)"
else
	status=$?
	if (( status != 2 )); then
		exit "$status"
	fi
	git worktree add -q --orphan -b "data-bootstrap-$$" "$data_dir"
	echo "no $branch branch yet, starting empty"
fi
