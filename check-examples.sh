#!/bin/bash
set -euo pipefail
test "$( id -un )" = fixture
ssh -G staging 2> /dev/null | grep -Fx 'hostname 127.0.0.1'
workspace=$PWD

cd "$workspace/phpinfo-compare"

# Compare the transcript from phpinfo-compare example 1 with its README block.
#
printf '%s\n' 'phpinfo-compare example 1'
{
snapshots=$( mktemp -d )
php -d upload_max_filesize=2M -r 'phpinfo( INFO_CONFIGURATION );' > "$snapshots/before.txt"
php -d upload_max_filesize=8M -r 'phpinfo( INFO_CONFIGURATION );' |
    ./compare.php --exit-zero "$snapshots/before.txt" -
} > actual 2>&1
cat actual
cmp actual - <<'EXPECTED'
2 differences
changed "PHP Core / upload_max_filesize (local)"  before="2M"  after="8M"
changed "PHP Core / upload_max_filesize (master)"  before="2M"  after="8M"
EXPECTED

# Compare the transcript from phpinfo-compare example 2 with its README block.
#
printf '%s\n' 'phpinfo-compare example 2'
{
status=0
php -d upload_max_filesize=2M -r 'phpinfo( INFO_CONFIGURATION );' |
    ./compare.php "$snapshots/before.txt" - || status=$?
printf 'Exit status %s\n' "$status"
} > actual 2>&1
cat actual
cmp actual - <<'EXPECTED'
0 differences
Exit status 0
EXPECTED

# Compare the transcript from phpinfo-compare example 3 with its README block.
#
printf '%s\n' 'phpinfo-compare example 3'
{
php <<'PHP'
<?php
use PhpInfoCompare\Comparator;

require_once __DIR__ . '/src/Comparator.php';

$before = file_get_contents( __DIR__ . '/tests/fixtures/before.txt' );
$after = file_get_contents( __DIR__ . '/tests/fixtures/after.html' );
$report = Comparator::compare( $before, $after );

foreach ( $report['rows'] as $row )
{
    printf( "%s %s (%s)\n", $row['status'], $row['name'], $row['scope'] );
}
PHP
} > actual 2>&1
cat actual
cmp actual - <<'EXPECTED'
changed memory_limit (local)
changed upload_max_filesize (master)
added new flag (local)
removed obsolete (local)
EXPECTED

cd "$workspace/rsync-over-ssh"

mkdir dist
printf '%s\n' 'body { color: navy }' > dist/app.css
printf '%s\n' 'console.log( "ready" )' > dist/app.js
printf '%s\n' '{}' > dist/app.js.map

# Compare the transcript from rsync-over-ssh example 1 with its README block.
#
printf '%s\n' 'rsync-over-ssh example 1'
{
remote=$( ssh -o BatchMode=yes -o StrictHostKeyChecking=yes staging 'mktemp -d' )
printf '%s\n' app.css app.js |
    ./rsync.sh --files-from - push ./dist staging "$remote"
} > actual 2>&1
cat actual
cmp actual - <<'EXPECTED'
Preview only. Add --apply to write changes.
<f+++++++++ app.css
<f+++++++++ app.js
EXPECTED

test ! -e "$remote/app.css"
test ! -e "$remote/app.js"

# Compare the transcript from rsync-over-ssh example 2 with its README block.
#
printf '%s\n' 'rsync-over-ssh example 2'
{
log=$( mktemp )
printf '%s\n' app.css app.js |
    ./rsync.sh --apply --files-from - push ./dist staging "$remote" > "$log"
cat "$log"
} > actual 2>&1
cat actual
cmp actual - <<'EXPECTED'
<f+++++++++ app.css
<f+++++++++ app.js
EXPECTED

cmp dist/app.css "$remote/app.css"
cmp dist/app.js "$remote/app.js"
test ! -e "$remote/app.js.map"
printf '%s\n' app.css app.js |
    ./rsync.sh --apply --files-from - push ./dist staging "$remote" > repeated
test ! -s repeated
printf '%s\n' 'Repeat deployment returned 0 and an empty log.'

# Compare the transcript from rsync-over-ssh example 3 with its README block.
#
printf '%s\n' 'rsync-over-ssh example 3'
{
restore=$( mktemp -d )
printf '%s\n' app.css |
    ./rsync.sh --apply --files-from - pull "$restore" staging "$remote"
cmp ./dist/app.css "$restore/app.css" && printf 'Restored copy matches.\n'
} > actual 2>&1
cat actual
cmp actual - <<'EXPECTED'
>f+++++++++ app.css
Restored copy matches.
EXPECTED

test ! -e "$restore/app.js"

printf '%s\n' 'All six README transcripts matched.'
