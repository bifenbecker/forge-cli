#!/bin/sh
set -eu

shell=${1:-sh}
stub_dir=$(mktemp -d "${TMPDIR:-/tmp}/forge-inline.XXXXXX")
trap 'rm -rf "$stub_dir"' EXIT

cat >"$stub_dir/gh" <<'EOF'
#!/bin/sh
printf '%s\n' "$0 $*" >>"$FORGE_TEST_CALLS"
exit 99
EOF
cp "$stub_dir/gh" "$stub_dir/glab"
chmod +x "$stub_dir/gh" "$stub_dir/glab"
export PATH="$stub_dir:$PATH"
export FORGE_TEST_CALLS="$stub_dir/calls"

head=1111111111111111111111111111111111111111
base=2222222222222222222222222222222222222222
for platform in github gitlab; do
    status=0
    FORGE_PLATFORM=$platform "$shell" bin/forge -R "$platform.com/example/repo" request comment inline 1 file 1 \
        --body test --head-sha "$head" --merge-base-sha "$base" 2>"$stub_dir/stderr" || status=$?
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
