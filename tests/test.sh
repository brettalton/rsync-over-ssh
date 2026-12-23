#!/bin/sh
# Run both ends of real rsync locally. No account, SSH service or network.
set -eu
cd "$(dirname "$0")/.."
script=$PWD/rsync.sh
work=$(mktemp -d "${TMPDIR:-/tmp}/rsync-test.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
work=$(pwd -P)
export HOME="$work/home" PATH="$work/bin:$PATH"
mkdir bin home 'local folder' 'other end' 'pull here'
cat > bin/ssh <<'EOF'
#!/bin/sh
set -eu
printf '%s\n' "$@" > "$HOME/args"
while [ "$#" -gt 0 ] && [ "$1" != test-host ]; do shift; done
[ "$#" -gt 0 ] || exit 98
shift
[ "$1" = rsync ] && [ "$2" = --server ] || exit 99
exec "$@"
EOF
chmod +x bin/ssh

run() { "${TEST_SHELL:-/bin/sh}" "$script" "$@"; }
reject() {
    code=0
    run "$@" >out 2>err || code=$?
    if [ "$code" -ne 2 ] || [ ! -s err ]; then
        printf 'Unexpected status %s for %s\n' "$code" "$*" >&2
        exit 1
    fi
}
run --help | grep -q 'push|pull'
reject
reject install
reject uninstall
reject run push
reject copy . test-host /ok
reject push missing test-host /ok
reject pull / test-host /ok
reject --delete pull home test-host /ok
reject --delete pull . test-host /ok
ln -s / root-link
reject push root-link test-host /ok
ln -s home home-link
reject --delete pull home-link test-host /ok
reject --port
reject --exclude-from
reject --remote-rsync
reject --dry-run --apply push . test-host /ok
reject --remote-rsync '/bin/rsync;false' push . test-host /ok
reject --exclude-from missing push . test-host /ok
for port in '' 0 0001 65536 '2 2' -1 '22 -v'; do
    reject --port "$port" push . test-host /ok
done
for target in '' -bad 'user@-host' '@host' 'user@@host' 'bad host' 'host:path' 'u;v@host'; do
    reject push . "$target" /ok
done
for path in '' / // '/./' '/a/..' '/a//b' '/a/../b' relative '/wild*' '/a?' '/a[b]' '/a\b'; do
    reject pull . test-host "$path"
done
[ ! -f "$HOME/args" ]

src='local folder'
dst="$work/other end"
printf 'contents\n' > "$src/file with spaces"
printf 'secret\n' > "$src/ignore.tmp"
ln -s 'file with spaces' "$src/link"
printf '*.tmp\n' > 'my excludes'
printf 'extra\n' > "$dst/keep"
run --port 2222 push "$src" demo@test-host "$dst/" >out
[ ! -e "$dst/file with spaces" ]
grep -qx '2222' "$HOME/args"
grep -qx 'demo' "$HOME/args"
grep -qx 'BatchMode=yes' "$HOME/args"
grep -qx 'StrictHostKeyChecking=yes' "$HOME/args"
grep -qx 'ForwardAgent=no' "$HOME/args"
grep -qx 'ClearAllForwardings=yes' "$HOME/args"
run --apply --exclude-from 'my excludes' push "$src/" test-host "$dst" >out
cmp "$src/file with spaces" "$dst/file with spaces"
[ -L "$dst/link" ] && [ -f "$dst/keep" ] && [ ! -e "$dst/ignore.tmp" ] || exit 1
run --delete --dry-run push "$src" test-host "$dst" >out
[ -f "$dst/keep" ]
run --apply --delete push "$src" test-host "$dst" >out
[ ! -e "$dst/keep" ]
run --apply pull 'pull here' test-host "$dst/" >out
printf 'extra\n' > 'pull here/destination only'
run --delete pull 'pull here' test-host "$dst" >out
[ -e 'pull here/destination only' ]
run --apply --delete pull 'pull here' test-host "$dst" >out
[ ! -e 'pull here/destination only' ]
cmp "$src/file with spaces" 'pull here/file with spaces'
run --apply pull 'pull here' test-host "$dst" >out
[ ! -s out ]

# Keep shell punctuation literal in directory names.
odd="$work/literal \$(echo nope) ; d'ir"
mkdir "$odd" './-dir:two'
run --apply push "$src" test-host "$odd" >out
run --apply pull '-dir:two' test-host "$odd" >out
cmp "$src/ignore.tmp" './-dir:two/ignore.tmp'

# Scheduled jobs need the exact process exit status.
cat > bin/rsync <<'EOF'
#!/bin/sh
case $* in *--version*) exit 0 ;; *) exit 23 ;; esac
EOF
chmod +x bin/rsync
code=0
run --apply push "$src" test-host "$dst" || code=$?
[ "$code" -eq 23 ]
printf 'All rsync checks passed with %s.\n' "${TEST_SHELL:-/bin/sh}"
