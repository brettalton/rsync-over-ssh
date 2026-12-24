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
    [ ! -s out ] || fail 'A diagnostic leaked into the transfer log.'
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
    expect_rejection --files-from
    expect_rejection --files-from missing pull . test-host /ok
    expect_rejection --files-from - --files-from - push . test-host /ok
    expect_rejection --from0 push . test-host /ok
    expect_rejection --files-from - -0 --exclude-from 'my excludes' push . test-host /ok
    expect_rejection --apply --delete --files-from - pull . test-host /ok
    expect_rejection --files-from 'my excludes' --delete push . test-host /ok

    for seconds in '' 0 0001 86401 9999999999999 -1 '2 hours'
    do
        expect_rejection --timeout "$seconds" push . test-host /ok
    done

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

    for remote_path in '' / // '/./' '/a/..' '/a//b' '/a/../b' relative '/wild*' '/a?' '/a[b]' '/a\b'
    do
        expect_rejection pull . test-host "$remote_path"
    done
}

test_installed_command()
{
    # Use the installed name from a different directory, just as a build script would.
    #
    cp "$script" bin/rsync-over-ssh
    chmod +x bin/rsync-over-ssh
    rsync-over-ssh --help > out
    grep -q '^Usage: rsync-over-ssh ' out || fail 'Help lost the installed command name.'

    code=0
    rsync-over-ssh --unknown > out 2> err || code=$?
    [ "$code" -eq 2 ] && [ ! -s out ] || fail 'Installed command mishandled a usage error.'
    grep -q '^rsync-over-ssh: ' err || fail 'Diagnostic lost the installed command name.'

    printf '%s\n' 'file with spaces' | rsync-over-ssh --files-from - push "$src" test-host "$dst" > out 2> err
    grep -q 'file with spaces' out || fail 'Installed command missed the piped filename.'
    [ ! -e "$dst/file with spaces" ] || fail 'Installed command wrote during preview.'
}

test_default_preview()
{
    # The preview should identify a pending change without copying it.
    #
    run_cli --port 2222 push "$src" demo@test-host "$dst/" > out 2> err
    grep -q 'Preview only' err || fail 'Preview warning missing.'
    grep -q 'file with spaces' out || fail 'Expected to see the proposed transfer.'
    [ ! -e "$dst/file with spaces" ] || fail 'Preview copied a file.'

    for option in 2222 demo BatchMode=yes StrictHostKeyChecking=yes ForwardAgent=no ClearAllForwardings=yes \
        RequestTTY=no ServerAliveInterval=15 ServerAliveCountMax=3
    do
        grep -qx "$option" "$HOME/args" || fail "Missing SSH argument '$option'."
    done
}

test_file_lists()
{
    # Run as an executable in a pipeline. The preview must leave the receiver empty.
    #
    selected="$work/selection"
    mkdir "$selected" "$src/nested"
    printf 'unlisted\n' > "$src/nested/other"
    printf '%s\n' 'file with spaces' | "$script" --files-from - push "$src" test-host "$selected" > out 2> err
    grep -q 'file with spaces' out || fail 'Preview missed the selected file.'
    grep -q 'Preview only' err || fail 'Missing preview diagnostic.'
    [ ! -e "$selected/file with spaces" ] || fail 'List preview wrote changes.'

    # NUL-delimited find output preserves embedded newlines without shell word splitting.
    #
    unusual=$( printf 'nested/line\nbreak.txt' )
    printf 'a single filename\n' > "$src/$unusual"
    ( cd "$src" && find . -type f -name '*.txt' -print0 ) |
        run_cli --timeout 30 --apply --from0 --files-from - push "$src" test-host "$selected" > out 2> err
    [ ! -s err ] || fail 'Unexpected diagnostics on a successful push.'
    cmp "$src/$unusual" "$selected/$unusual"
    [ ! -e "$selected/nested/other" ] || fail 'Push copied an unlisted sibling.'
    [ ! -e "$selected/file with spaces" ] || fail 'Push ignored the selection.'

    # A colon in the list filename must stay local. A bare directory must not recurse.
    #
    printf '%s\n' nested 'file with spaces' ignore.tmp > 'host:my list'
    run_cli --apply --files-from 'host:my list' --exclude-from 'my excludes' push "$src" test-host "$selected" > out
    cmp "$src/file with spaces" "$selected/file with spaces"
    [ ! -e "$selected/ignore.tmp" ] || fail 'List bypassed exclusions.'
    [ ! -e "$selected/nested/other" ] || fail 'Listing a directory enabled recursion.'

    # An empty list should never turn into a full pull.
    #
    mkdir subset
    run_cli --apply --files-from - pull subset test-host "$selected" < /dev/null > out
    [ ! -s out ] && [ ! -e subset/nested ] || fail 'An empty list transferred data.'
    : | run_cli --apply --files-from - pull subset test-host "$selected" > out
    [ ! -s out ] && [ ! -e subset/nested ] || fail 'An empty pipe transferred data.'
    printf '%s\0' "$unusual" | run_cli --apply --files-from - -0 pull subset test-host "$selected" > out
    cmp "$selected/$unusual" "subset/$unusual"
    [ ! -e 'subset/file with spaces' ] || fail 'Pull copied an unlisted sibling.'
}

test_asset_deployment()
{
    # Only the assets from the build manifest belong on staging. Keep the source map private.
    #
    staging="$work/staging"
    mkdir dist "$staging" recovered
    printf 'body { color: navy }\n' > dist/app.css
    printf 'console.log( "ready" )\n' > dist/app.js
    printf '{}\n' > dist/app.js.map
    printf '%s\n' app.css app.js > manifest

    run_cli --files-from - push ./dist test-host "$staging" < manifest > preview 2> err
    grep -qx 'Preview only. Add --apply to write changes.' err
    [ ! -e "$staging/app.css" ] && [ ! -e "$staging/app.js" ] || fail 'Preview wrote the build.'

    run_cli --apply --files-from - push ./dist test-host "$staging" < manifest > published
    cmp preview published
    cmp published - <<'EXPECTED'
<f+++++++++ app.css
<f+++++++++ app.js
EXPECTED
    cat published
    cmp dist/app.css "$staging/app.css"
    cmp dist/app.js "$staging/app.js"
    [ ! -e "$staging/app.js.map" ] || fail 'A source map was published.'

    # A second deployment should be quiet. Recovery must leave the original build intact.
    #
    run_cli --apply --files-from - push ./dist test-host "$staging" < manifest > repeated
    [ ! -s repeated ] || fail 'An unchanged build was copied again.'
    printf '%s\n' app.css | run_cli --apply --files-from - pull recovered test-host "$staging" > out
    grep -Fxq '>f+++++++++ app.css' out
    cmp dist/app.css recovered/app.css
    [ ! -e recovered/app.js ] || fail 'Restore included an unrequested file.'
}

test_script_input()
{
    # A scheduler can feed several jobs to a loop on stdin without losing the next job.
    #
    printf '%s\n' first second |

    while IFS= read -r job
    do
        run_cli --timeout 60 push "$src" test-host "$dst" > out 2> err
        printf '%s\n' "$job"
    done > jobs.log

    [ "$( wc -l < jobs.log )" -eq 2 ] || fail 'A transfer consumed input intended for the caller.'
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

    code=0
    PATH="$work/failure:$PATH" run_cli --apply --files-from - pull "$src" test-host "$dst" < /dev/null || code=$?
    [ "$code" -eq 23 ] || fail 'Empty-list pull lost the transfer failure.'
}

# In zsh, $0 and EXIT traps are local to the current function. Set up both at script scope.
#
project=$( CDPATH='' cd -P "$( dirname "$0" )/.." && pwd -P )
script="$project/rsync.sh"
work=$( mktemp -d "${TMPDIR:-/tmp}/rsync-test.XXXXXXXX" )
trap 'rm -rf "$work"' EXIT

prepare_workspace

test_invalid_arguments
test_path_guards
test_installed_command
test_default_preview
test_file_lists
test_asset_deployment
test_script_input
test_push
test_pull
test_literal_paths
test_transfer_failure

printf 'All rsync checks passed with %s.\n' "${TEST_SHELL:-/bin/sh}"
