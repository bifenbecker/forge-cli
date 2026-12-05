#!/bin/sh
set -eu

shell=${1:-sh}
stub_dir=$(mktemp -d "${TMPDIR:-/tmp}/forge-inline.XXXXXX")
trap 'rm -rf "$stub_dir"' EXIT

cat >"$stub_dir/gh" <<'EOF'
#!/bin/sh
set -eu
printf '%s\n' "$0 $*" >>"$FORGE_TEST_CALLS"
case "${0##*/}:$*" in
    'gh:pr view 1 -R github.com/example/repo --json headRefOid --jq .headRefOid')
        printf '%s\n' "$FORGE_TEST_HEAD"
        ;;
    "gh:api --hostname github.com repos/example/repo/pulls/1/comments -X POST -f body=test -f commit_id=$FORGE_TEST_HEAD -f path=new/file -f side=RIGHT -F line=7")
        jq -n --arg head "$FORGE_TEST_HEAD" \
            '{id: 42, path: "new/file", line: 7, commit_id: $head, html_url: "https://example.test/comment"}'
        ;;
    'gh:api --hostname github.com graphql '*)
        printf '%s\n' '[{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[{"id":"thread","comments":{"nodes":[{"databaseId":42}]}}]}}}}}]'
        ;;
    'glab:api --hostname gitlab.com projects/example%2Frepo/merge_requests/1')
        jq -n --arg head "$FORGE_TEST_HEAD" --arg base "$FORGE_TEST_BASE" --arg start "$FORGE_TEST_START" \
            '{sha: $head, diff_refs: {head_sha: $head, base_sha: $base, start_sha: $start}}'
        ;;
    'glab:api --hostname gitlab.com projects/example%2Frepo/merge_requests/1/discussions -X POST --input - -H Content-Type: application/json')
        jq -e --arg head "$FORGE_TEST_HEAD" --arg base "$FORGE_TEST_BASE" --arg start "$FORGE_TEST_START" \
            --arg old "$FORGE_TEST_OLD_PATH" --arg returned_base "${FORGE_TEST_RETURNED_BASE:-$FORGE_TEST_BASE}" '
            select(. == {body: "test", position: {
                position_type: "text", head_sha: $head, base_sha: $base, start_sha: $start,
                old_path: $old, new_path: "new/file", new_line: 7
            }})
            | {id: "thread", notes: [{id: 42, position: (.position + {base_sha: $returned_base})}]}
        '
        ;;
    *) exit 99 ;;
esac
EOF
cp "$stub_dir/gh" "$stub_dir/glab"
chmod +x "$stub_dir/gh" "$stub_dir/glab"
export PATH="$stub_dir:$PATH"
export FORGE_TEST_CALLS="$stub_dir/calls"
export FORGE_TEST_HEAD=abcdefabcdefabcdefabcdefabcdefabcdefabcd
export FORGE_TEST_BASE=2222222222222222222222222222222222222222
export FORGE_TEST_START=3333333333333333333333333333333333333333
export FORGE_TEST_OLD_PATH=old/file

run_inline() {
    test_platform=$1
    shift
    FORGE_PLATFORM=$test_platform "$shell" bin/forge -R "$test_platform.com/example/repo" \
        request comment inline 1 new/file 7 --body test "$@"
}

for platform in github gitlab; do
    status=0
    run_inline "$platform" --head-sha "$FORGE_TEST_HEAD" --merge-base-sha "$FORGE_TEST_BASE" \
        2>"$stub_dir/stderr" || status=$?
    if [ -s "$FORGE_TEST_CALLS" ]; then
        printf '%s: unexpected platform CLI call:\n' "$platform" >&2
        cat "$FORGE_TEST_CALLS" >&2
        exit 1
    fi
    if [ "$status" -ne 3 ]; then
        printf '%s: expected exit 3, got %s\n' "$platform" "$status" >&2
        cat "$stub_dir/stderr" >&2
        exit 1
    fi
done

head_upper=$(printf '%s' "$FORGE_TEST_HEAD" | tr 'abcdef' 'ABCDEF')
github=$(run_inline github --head-sha "$head_upper" --old-path old/file --json)
gitlab=$(run_inline gitlab --head-sha "$head_upper" --old-path old/file --json)
if grep -q ' pr view ' "$FORGE_TEST_CALLS"; then
    printf 'github: used the current head despite --head-sha\n' >&2
    exit 1
fi
jq -e --arg head "$FORGE_TEST_HEAD" '
    . == {thread_id: "thread", comment_id: 42, path: "new/file", line: 7,
          url: "https://example.test/comment", old_path: null, head_sha: $head, merge_base_sha: null}
' >/dev/null <<EOF
$github
EOF
jq -e --arg head "$FORGE_TEST_HEAD" --arg base "$FORGE_TEST_BASE" '
    . == {thread_id: "thread", comment_id: 42, path: "new/file", line: 7,
          url: "https://gitlab.com/example/repo/-/merge_requests/1#note_42", old_path: "old/file",
          head_sha: $head, merge_base_sha: $base}
' >/dev/null <<EOF
$gitlab
EOF
returned_base=$(FORGE_TEST_RETURNED_BASE="$FORGE_TEST_START" \
    run_inline gitlab --head-sha "$FORGE_TEST_HEAD" --old-path old/file --jq .merge_base_sha)
test "$returned_base" = "$FORGE_TEST_START"

: >"$FORGE_TEST_CALLS"
status=0
run_inline gitlab --head-sha "$FORGE_TEST_BASE" 2>"$stub_dir/stderr" || status=$?
if [ "$status" -ne 1 ] || grep -q ' -X POST ' "$FORGE_TEST_CALLS"; then
    printf 'gitlab: expected a head mismatch without publishing\n' >&2
    cat "$stub_dir/stderr" >&2
    exit 1
fi

FORGE_TEST_OLD_PATH=new/file
test "$(run_inline github)" = thread
test "$(run_inline gitlab)" = thread
