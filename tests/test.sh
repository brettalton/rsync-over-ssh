#!/bin/sh
# Exercise both ends of real rsync on disposable directories without a network connection.
#

set -eu

fail()
{
    printf 'Test failed. %s\n' "$1" >&2
    exit 1
}

run_cli()
{
    "${TEST_SHELL:-/bin/sh}" "$script" "$@"
}

# Invalid commands must explain the problem and fail before starting SSH.
#
expect_rejection()
{
    code=0
    run_cli "$@" > out 2> err || code=$?

    if [ "$code" -ne 2 ] || [ ! -s err ]
    then
        fail "Expected a usage error for '$*', got status $code."
    fi

    [ ! -e "$HOME/args" ] || fail "Unexpected SSH connection for '$*'."
}

# Record the SSH arguments, then run the requested rsync server on this machine.
#
install_test_transport()
{
    cat > bin/ssh <<'EOF'
#!/bin/sh
set -eu

printf '%s\n' "$@" > "$HOME/args"

while [ "$#" -gt 0 ] && [ "$1" != test-host ]
do
    shift
done

[ "$#" -gt 0 ] || exit 98
shift

[ "$1" = rsync ] && [ "$2" = --server ] || exit 99
exec "$@"
EOF

    chmod +x bin/ssh
}

prepare_workspace()
{
    # Resolve the script before changing into the test workspace.
    #
    project=$( CDPATH='' cd -P "$( dirname "$0" )/.." && pwd -P )
    script="$project/rsync.sh"

    work=$( mktemp -d "${TMPDIR:-/tmp}/rsync-test.XXXXXXXX" )
    trap 'rm -rf "$work"' EXIT
    cd "$work"
    work=$( pwd -P )

    # A private home directory lets us test the deletion guards without touching user data.
    #
    export HOME="$work/home"
    export PATH="$work/bin:$PATH"
    mkdir bin home
    install_test_transport

    src='local folder'
    dst="$work/other end"
    mkdir "$src" "$dst"

    printf 'contents\n' > "$src/file with spaces"
    printf 'secret\n' > "$src/ignore.tmp"
    ln -s 'file with spaces' "$src/link"
    printf '*.tmp\n' > 'my excludes'
}

test_invalid_arguments()
{
    run_cli --help > out
    grep -q 'push|pull' out || fail 'Help did not list both directions.'

    # The retired installer commands must never change keys or schedules.
    #
    expect_rejection
    expect_rejection install
    expect_rejection uninstall
    expect_rejection run push
    expect_rejection copy . test-host /ok

    expect_rejection --port
    expect_rejection --exclude-from
    expect_rejection --remote-rsync
    expect_rejection --dry-run --apply push . test-host /ok
    expect_rejection --remote-rsync '/bin/rsync;false' push . test-host /ok
    expect_rejection --exclude-from missing push . test-host /ok

    for port in '' 0 0001 65536 '2 2' -1 '22 -v'
    do
        expect_rejection --port "$port" push . test-host /ok
    done

    for target in '' -bad 'user@-host' '@host' 'user@@host' 'bad host' 'host:path' 'u;v@host'
    do
        expect_rejection push . "$target" /ok
    done
}

test_path_guards()
{
    # Symlinks must not hide the filesystem root, the home directory or a parent.
    #
    ln -s / root-link
    ln -s home home-link

    expect_rejection push missing test-host /ok
    expect_rejection pull / test-host /ok
    expect_rejection push root-link test-host /ok
    expect_rejection --delete pull home test-host /ok
    expect_rejection --delete pull home-link test-host /ok
    expect_rejection --delete pull . test-host /ok

    for path in '' / // '/./' '/a/..' '/a//b' '/a/../b' relative '/wild*' '/a?' '/a[b]' '/a\b'
    do
        expect_rejection pull . test-host "$path"
    done
}

test_default_preview()
{
    # The preview should identify a pending change without copying it.
    #
    run_cli --port 2222 push "$src" demo@test-host "$dst/" > out 2> err
    grep -q 'Preview only' err || fail 'Preview warning missing.'
    grep -q 'file with spaces' out || fail 'Expected to see the proposed transfer.'
    [ ! -e "$dst/file with spaces" ] || fail 'Preview copied a file.'

    for option in 2222 demo BatchMode=yes StrictHostKeyChecking=yes ForwardAgent=no ClearAllForwardings=yes
    do
        grep -qx "$option" "$HOME/args" || fail "Missing SSH argument '$option'."
    done
}

test_push()
{
    printf 'extra\n' > "$dst/keep"

    run_cli --apply --exclude-from 'my excludes' push "$src/" test-host "$dst" > out
    cmp "$src/file with spaces" "$dst/file with spaces"
    [ -L "$dst/link" ] || fail 'Push did not preserve the symlink.'
    [ ! -e "$dst/ignore.tmp" ] || fail 'Push ignored the exclusion file.'
    [ -f "$dst/keep" ] || fail 'A normal push deleted a destination file.'

    # Deletion needs both flags. A preview must leave destination-only files intact.
    #
    run_cli --delete --dry-run push "$src" test-host "$dst" > out 2> err
    [ -f "$dst/keep" ] || fail 'Deletion preview removed a remote file.'

    run_cli --apply --delete push "$src" test-host "$dst" > out
    [ ! -e "$dst/keep" ] || fail 'Mirror did not remove the extra remote file.'
}

test_pull()
{
    # Give pull its own fixture so it can be tested independently of push.
    #
    remote="$work/pull source"
    restore='pull here'
    mkdir "$remote" "$restore"
    printf 'restored\n' > "$remote/file with spaces"
    printf 'extra\n' > "$restore/destination only"

    run_cli --apply pull "$restore" test-host "$remote/" > out
    cmp "$remote/file with spaces" "$restore/file with spaces"
    [ -f "$restore/destination only" ] || fail 'A normal pull deleted a local file.'

    run_cli --delete pull "$restore" test-host "$remote" > out 2> err
    [ -f "$restore/destination only" ] || fail 'Deletion preview removed a local file.'

    run_cli --apply --delete pull "$restore" test-host "$remote" > out
    [ ! -e "$restore/destination only" ] || fail 'Mirror did not remove the extra local file.'
    cmp "$remote/file with spaces" "$restore/file with spaces"

    # A second transfer of unchanged files should report no work.
    #
    run_cli --apply pull "$restore" test-host "$remote" > out
    [ ! -s out ] || fail 'Repeated pull reported changes.'
}

test_literal_paths()
{
    # Keep shell punctuation literal and treat a leading dash and colon as local path data.
    #
    odd="$work/literal \$(echo nope) ; d'ir"
    mkdir "$odd" './-dir:two'

    run_cli --apply push "$src" test-host "$odd" > out
    run_cli --apply pull '-dir:two' test-host "$odd" > out
    cmp "$src/ignore.tmp" './-dir:two/ignore.tmp'
}

test_transfer_failure()
{
    # Pass the capability check, then simulate a partial transfer from a scheduled job.
    #
    mkdir failure
    cat > failure/rsync <<'EOF'
#!/bin/sh

case $* in
    *--version*)
        exit 0
        ;;
    *)
        exit 23
        ;;
esac
EOF

    chmod +x failure/rsync
    code=0
    PATH="$work/failure:$PATH" run_cli --apply push "$src" test-host "$dst" || code=$?
    [ "$code" -eq 23 ] || fail "Expected rsync exit 23, got $code."
}

prepare_workspace

test_invalid_arguments
test_path_guards
test_default_preview
test_push
test_pull
test_literal_paths
test_transfer_failure

printf 'All rsync checks passed with %s.\n' "${TEST_SHELL:-/bin/sh}"
