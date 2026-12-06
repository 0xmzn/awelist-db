#!/usr/bin/env bash
set -euo pipefail

lists_file=${LISTS_FILE:-lists.txt}
data_dir=${DATA_DIR:-data}
shard=${SHARD:-auto}
shards=${SHARDS:-7}
only=${ONLY:-}
awelist=${AWELIST:-awelist}
awelist_version=${AWELIST_VERSION:-$(tr -d '[:space:]' < awelist.version)}

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

log() { printf '%s %s\n' "$(date -u +%H:%M:%S)" "$*" >&2; }

read_lists() {
	grep -v '^[[:space:]]*#' "$lists_file" | sed -e 's/[[:space:]]//g' -e '/^$/d'
}

shard_of() {
	local sum
	sum=$(printf '%s' "${1,,}" | cksum)
	echo $((${sum%% *} % shards))
}

select_lists() {
	local repo
	if [[ -n $only ]]; then
		tr ' ,' '\n' <<<"$only" | sed '/^$/d'
		return
	fi
	while read -r repo; do
		if [[ $shard == all ]] || (($(shard_of "$repo") == shard)); then
			echo "$repo"
		fi
	done < <(read_lists)
}

write_source() {
	local dir=$1
	shift
	jq -n "$@" >"$dir/source.json.tmp"
	mv "$dir/source.json.tmp" "$dir/source.json"
}

fail_list() {
	local repo=$1 dir=$2 status=$3 detail=$4
	log "$repo: $status"
	rm -f "$dir/awelist.yaml" "$dir/awelist.lock"
	write_source "$dir" \
		--arg repo "$repo" --arg status "$status" --arg detail "$detail" \
		--arg version "$awelist_version" --arg checked "$(now)" \
		'{repo: $repo, status: $status, detail: $detail, awelist_version: $version, checked_at: $checked}'
}

refresh_list() {
	local repo=$1
	local dir="$data_dir/lists/$repo"
	local tmp prev sha prev_sha prev_version imported_at import_json
	tmp=$(mktemp -d -p "$work")
	mkdir -p "$dir"

	if ! gh api "repos/$repo/readme" >"$tmp/meta.json" 2>"$tmp/err"; then
		fail_list "$repo" "$dir" readme_unavailable "$(head -c 300 "$tmp/err")"
		return 1
	fi
	sha=$(jq -r .sha "$tmp/meta.json")

	prev="$dir/source.json"
	prev_sha=$(jq -r '.readme.sha // empty' "$prev" 2>/dev/null || true)
	prev_version=$(jq -r '.awelist_version // empty' "$prev" 2>/dev/null || true)
	imported_at=$(jq -r '.imported_at // empty' "$prev" 2>/dev/null || true)
	import_json=$(jq -c '.import // empty' "$prev" 2>/dev/null || true)

	if [[ ! -f $dir/awelist.yaml || $sha != "$prev_sha" || $awelist_version != "$prev_version" || -z $import_json ]]; then
		if ! gh api -H 'Accept: application/vnd.github.raw' "repos/$repo/readme" >"$tmp/README.md" 2>"$tmp/err"; then
			fail_list "$repo" "$dir" readme_unavailable "$(head -c 300 "$tmp/err")"
			return 1
		fi
		if ! "$awelist" --file "$dir/awelist.yaml" --lock "$dir/awelist.lock" import --force --json "$tmp/README.md" >"$tmp/import.json" 2>"$tmp/err"; then
			fail_list "$repo" "$dir" unparseable "$(sed "s|$tmp/||g" "$tmp/err" | head -c 300)"
			return 1
		fi
		import_json=$(jq -c . "$tmp/import.json")
		imported_at=$(now)
		log "$repo: imported $(jq -r .links <<<"$import_json") links"
	fi

	if ! "$awelist" --file "$dir/awelist.yaml" --lock "$dir/awelist.lock" enrich >"$tmp/enrich.out" 2>"$tmp/err"; then
		fail_list "$repo" "$dir" enrich_failed "$(head -c 300 "$tmp/err")"
		return 1
	fi
	log "$repo: $(grep '^Summary:' "$tmp/enrich.out" || echo enriched)"

	write_source "$dir" \
		--arg repo "$repo" \
		--arg version "$awelist_version" \
		--arg imported "$imported_at" \
		--arg checked "$(now)" \
		--argjson meta "$(jq -c '{path, sha, url: .html_url}' "$tmp/meta.json")" \
		--argjson import "$import_json" \
		--argjson repos "$(jq -c '[.repos[].status] | {total: length, ok: map(select(. == "ok")) | length, not_found: map(select(. == "not_found")) | length, unsupported: map(select(. == "unsupported")) | length}' "$dir/awelist.lock")" \
		--arg enriched "$(jq -r .updated_at "$dir/awelist.lock")" \
		--rawfile warnings "$tmp/err" \
		'{repo: $repo, status: "ok", readme: $meta, awelist_version: $version, imported_at: $imported, enriched_at: $enriched, checked_at: $checked, import: $import, repos: $repos, warnings: ($warnings | split("\n") | map(select(length > 0)))}'
}

prune_removed() {
	local dir repo
	[[ -d $data_dir/lists ]] || return 0
	while read -r dir; do
		repo=${dir#"$data_dir/lists/"}
		if ! read_lists | grep -qixF "$repo"; then
			log "$repo: removed from $lists_file, deleting its data"
			rm -rf "$dir"
		fi
	done < <(find "$data_dir/lists" -mindepth 2 -maxdepth 2 -type d)
	find "$data_dir/lists" -mindepth 1 -maxdepth 1 -type d -empty -delete
}

write_index() {
	local files=()
	mapfile -t files < <(find "$data_dir/lists" -name source.json 2>/dev/null | sort)
	jq -s --arg generated "$(now)" --arg version "$awelist_version" \
		'{generated_at: $generated, awelist_version: $version, lists: (map({repo, status, title: .import.title, links: .import.links, categories: .import.categories, repos, imported_at, enriched_at, checked_at, detail}) | sort_by(.repo | ascii_downcase))}' \
		"${files[@]}" >"$data_dir/index.json"
}

graphql_remaining() {
	gh api rate_limit --jq '"\(.resources.graphql.remaining)/\(.resources.graphql.limit), resets \(.resources.graphql.reset | todate)"' 2>/dev/null || echo unknown
}

write_summary() {
	local processed=$1 failed=$2 budget_start=$3 budget_end=$4
	[[ -n ${GITHUB_STEP_SUMMARY:-} ]] || return 0
	{
		echo "## awelist-db refresh"
		echo
		echo "Shard: \`$shard\` of $shards · lists processed: $processed · failed: $failed · awelist \`${awelist_version:0:12}\`"
		echo
		echo "GraphQL budget: $budget_start → $budget_end"
		echo
		echo "| List | Status | Links | OK | Not found | Unsupported |"
		echo "|---|---|---|---|---|---|"
		jq -r --argjson sel "$(printf '%s\n' "${selected[@]}" | jq -R . | jq -s .)" \
			'.lists[] | select(.repo as $r | $sel | index($r)) | "| \(.repo) | \(.status) | \(.links // "") | \(.repos.ok // "") | \(.repos.not_found // "") | \(.repos.unsupported // "") |"' \
			"$data_dir/index.json"
	} >>"$GITHUB_STEP_SUMMARY"
}

main() {
	work=$(mktemp -d)
	trap 'rm -rf "$work"' EXIT
	if [[ $shard == auto ]]; then
		shard=$((10#$(date -u +%j) % shards))
	fi
	mapfile -t selected < <(select_lists)
	if [[ -n ${DRY_RUN:-} ]]; then
		printf '%s\n' "${selected[@]}"
		return
	fi
	mkdir -p "$data_dir/lists"
	log "refreshing ${#selected[@]} lists (shard $shard of $shards, awelist ${awelist_version:0:12})"

	local repo failed=0 budget_start budget_end
	budget_start=$(graphql_remaining)
	log "graphql budget: $budget_start"
	for repo in "${selected[@]}"; do
		refresh_list "$repo" || failed=$((failed + 1))
	done

	budget_end=$(graphql_remaining)
	prune_removed
	write_index
	write_summary "${#selected[@]}" "$failed" "$budget_start" "$budget_end"
	log "done: ${#selected[@]} lists, $failed failed, graphql budget $budget_start -> $budget_end"

	if ((${#selected[@]} > 0 && failed == ${#selected[@]})); then
		log "every list failed, treating the run as broken"
		exit 1
	fi
}

main "$@"
