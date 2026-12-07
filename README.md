# awelist-db

Repository stats for the links in [awesome lists](https://github.com/sindresorhus/awesome), parsed and enriched with [awelist](https://github.com/0xmzn/awelist) and refreshed daily by GitHub Actions.

For every list in [`lists.txt`](lists.txt), the refresh job:

1. fetches the list's README and imports it with `awelist import` when the README or the awelist version changed,
2. runs `awelist enrich`, which fetches stars, archived status and last commit date for GitHub repositories,
3. writes the results to the [`data`](../../tree/data) branch.

## Using the data

Each published snapshot is kept as a commit on the `data` branch. The latest
snapshot is available at the branch tip. Earlier retained snapshots can be
found in the [commit history](../../commits/data).

```
index.json                        one summary row per list
lists/<owner>/<repo>/
  awelist.yaml                    categories and links parsed from the README
  awelist.lock                    stats per link (awelist lock format, version 1)
  source.json                     README sha, awelist version, parse and enrichment summary
```

Raw URLs for the latest snapshot:

```
https://raw.githubusercontent.com/0xmzn/awelist-db/data/index.json
https://raw.githubusercontent.com/0xmzn/awelist-db/data/lists/avelino/awesome-go/awelist.lock
```

For an earlier snapshot, the commit ID can be used in place of `data` in the
raw URL.

`awelist.lock` is keyed by normalized URL (`github.com/owner/repo`). See awelist's [lock file documentation](https://github.com/0xmzn/awelist#the-lock-file-awelistlock) for its format. Because the format is a flat map, lock files from several lists can be merged by merging their `repos` maps.

`source.json` has a `status`:

| Status | Meaning |
|---|---|
| `ok` | parsed and enriched |
| `unparseable` | the README had no entries awelist could parse (for example a non-Markdown README) |
| `readme_unavailable` | the repository or its README couldn't be fetched |
| `enrich_failed` | `awelist enrich` exited with an error |

## Schedule

The [refresh workflow](.github/workflows/refresh.yml) runs daily. Lists are split into 7 shards by a checksum of their lowercased `owner/repo`, and one shard is refreshed per day, so each list is refreshed once a week on a fixed day. Adding or removing lists doesn't move the others to a different day. It uses the workflow's built-in `GITHUB_TOKEN` and stays well under its rate limit. Links to other hosts (including GitLab, for now) are recorded as unsupported or not enriched.

Run it by hand from the Actions tab with:

- `shard`: `auto` (today's shard), `all`, or a shard number from `0` to `6`
- `only`: a comma-separated list of `owner/repo` to refresh instead of a shard

## Adding or removing a list

Edit [`lists.txt`](lists.txt) in a pull request: one `owner/repo` per line, `#` for comments. When a list is removed from `lists.txt`, its data is removed from the next snapshot. The data is still available in earlier snapshots.

[`awelist.version`](awelist.version) pins the awelist release (or commit) used by the job. Changing it re-imports every list on its next refresh.

## Running locally

Needs `gh`, `jq` and `awelist` on `PATH`, and `GITHUB_TOKEN` set:

```bash
ONLY=sfischer13/awesome-ledger DATA_DIR=/tmp/awelist-db ./scripts/refresh.sh
SHARD=3 DRY_RUN=1 ./scripts/refresh.sh    # print the lists in shard 3 without refreshing them
```
