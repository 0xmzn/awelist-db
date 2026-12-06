#!/usr/bin/env bash
set -euo pipefail

data_dir=${1:-data}
branch=${DATA_BRANCH:-data}
remote=${REMOTE:-origin}
message=${MESSAGE:-"data: refresh $(date -u +%Y-%m-%dT%H:%M:%SZ)"}

cd "$data_dir"
git checkout -q --orphan "publish-$$"
git rm -rq --cached . >/dev/null 2>&1 || true
git add -A
git -c user.name="github-actions[bot]" \
	-c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
	commit -q -m "$message"
git push -q --force "$remote" "HEAD:refs/heads/$branch"
echo "published $(git rev-parse --short HEAD) to $branch ($(git ls-files | wc -l) files)"
