#!/bin/bash

# This cloud-init payload runs only in a disposable Ubuntu guest with no forwarded ports.
#
set -euo pipefail
test -e /dev/disk/by-label/cidata
test "$( cat /var/lib/cloud/data/instance-id )" = readme-verification-20261224
test "$( id -u )" = 0
trap 'sleep 1; poweroff' EXIT

# The login service resets the main console while packages are installing.
#
stty -F /dev/ttyS1 115200
exec > /dev/ttyS1 2>&1

report_error()
{
    echo "GUEST ERROR at line $1 with status $2"
    tail -n 5 /var/tmp/apt-*.log 2> /dev/null || true
    tail -n 10 /home/fixture/*/actual 2> /dev/null || true
}

trap 'report_error "$LINENO" "$?"' ERR

printf '%s\n' 'GUEST CHECKS BEGIN'
source /etc/os-release
echo "Release $PRETTY_NAME"
uname -srmo
mkdir -p /run/inputs
mount -o ro /dev/disk/by-label/cidata /run/inputs
test "$PRETTY_NAME" = "$( cat /run/inputs/expected )"

export DEBIAN_FRONTEND=noninteractive
echo 'Preparing distribution packages'
apt-get -qq update > /var/tmp/apt-update.log
apt-get install -qq -y --no-install-recommends php-cli php-xml rsync openssh-server openssh-client shellcheck > /var/tmp/apt-install.log
php --version | sed -n '1p'
rsync --version | sed -n '1p'
ssh -V
systemctl start ssh.service
echo 'Preparing the test account'

# Run both projects as an ordinary user. Keep the test identity confined to this guest.
#
useradd -m -s /bin/bash fixture
cd /home/fixture
tar -xf /run/inputs/php.tar
tar -xf /run/inputs/rsync.tar
cp /run/inputs/checks.sh .
mkdir -m 700 .ssh
ssh-keygen -q -t ed25519 -N '' -f .ssh/id_ed25519
cp .ssh/id_ed25519.pub .ssh/authorized_keys
printf '127.0.0.1 ' > .ssh/known_hosts
cat /etc/ssh/ssh_host_ed25519_key.pub >> .ssh/known_hosts
printf '%s\n' 'Host staging' '    HostName 127.0.0.1' '    IdentitiesOnly yes' > .ssh/config
chown -R fixture:fixture /home/fixture

runuser -u fixture -- bash -e <<'TESTS'
cd /home/fixture
id -un
php phpinfo-compare/tests/test.php
sh phpinfo-compare/tests/test-cli.sh
shellcheck rsync-over-ssh/rsync.sh rsync-over-ssh/tests/test.sh
sh rsync-over-ssh/tests/test.sh
bash checks.sh
TESTS

printf '%s\n' 'GUEST CHECKS PASSED'
