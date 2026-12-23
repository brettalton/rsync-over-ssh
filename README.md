# rsync-over-ssh

Preview and copy a directory over SSH with one small POSIX shell script.
Push and pull use the same argument order. The local directory comes first.
Every run previews the transfer unless you add **`--apply`**.

## Requirements

- Linux or macOS with `/bin/sh`, OpenSSH and a maintained rsync 3.x on
  both machines. Use a current, patched package with protected arguments
  (`-s`). Some macOS installations include an incompatible `openrsync`.
  Install `brew install rsync` and put Homebrew first in your `PATH`.
- An existing local directory and an SSH login that works without prompts.
  An SSH config alias can supply the user, port, identity file and jump host.
  Verify the server fingerprint independently before trusting a new host.
  The wrapper requires a known host key, uses batch mode and disables
  agent and port forwarding.

Clone the repository or download and extract the ZIP from GitHub's **Code**
menu. For a single file use the **Raw** view. If the first line starts with
`<!DOCTYPE html>`, you saved the GitHub page. The script starts with
`#!/bin/sh`. Run `chmod +x rsync.sh` if needed.

## First transfer

Replace the example host and paths with your own. Make sure the remote
parent directory exists and the account has the required access.

```sh
rsync --version
ssh backup 'rsync --version'
./rsync.sh push "$HOME/Projects" backup /srv/copies/projects
```

Review the itemized changes. Repeat with `--apply` to write files.

```sh
./rsync.sh --apply push "$HOME/Projects" backup /srv/copies/projects
```

To pull a copy into an existing local directory, preview it first.

```sh
mkdir -p "$HOME/Restore"
./rsync.sh pull "$HOME/Restore" backup /srv/copies/projects
./rsync.sh --apply pull "$HOME/Restore" backup /srv/copies/projects
```

Both directions copy the **contents** of the source. A trailing slash is
optional. A file named `Projects/notes.txt` lands at
`/srv/copies/projects/notes.txt`. Matching destination files may be
replaced. A sync is a single current copy. Keep separate versioned backups.

## Options

```text
./rsync.sh [options] push|pull LOCAL_DIR [USER@]HOST /REMOTE_DIR
```

| Option | Effect |
| --- | --- |
| `--dry-run` | Preview only, the default |
| `--apply` | Write changes and return rsync's exit status |
| `--delete` | Include destination-only entries in the proposed removals |
| `--port 2222` | Override the port in SSH config |
| `--exclude-from FILE` | Read rsync exclusion patterns from a local file |
| `--remote-rsync PATH` | Select an absolute remote rsync path such as `/opt/homebrew/bin/rsync` |
| `--help` | Show the argument order and options |

Quote paths containing spaces. Use an SSH alias for IPv6 addresses or
unusual usernames. Remote directories must be literal absolute paths
without wildcards, backslashes, repeated separators or dot segments.
The script refuses the filesystem root. It also refuses a local pull
with deletion into your home directory or its ancestors. It cannot
check remote symlinks or detect a missing source mount. Verify both
endpoints, especially before mirroring an empty directory.

### Mirroring and exclusions

```sh
./rsync.sh --delete --exclude-from excludes.txt push ./build deploy@example.org /srv/site
```

Review every deletion before adding `--apply`. An empty source can clear
the destination. Exclusions normally protect matching destination files
from deletion. A preview contacts the host and reads metadata. The file
list can change between preview and execution.

The transfer uses `-rlpt` for recursion, symlinks, permissions and times.
It relies on rsync's normal size and modification time checks. Ownership,
devices, hard-link relationships, ACLs and extended attributes (including
Mac metadata) are outside this preset. Use trusted sources and destinations.

## Migrating an old installation

The historical `install`, `uninstall` and `run` commands exit with an error.
The old installer could overwrite a crontab, and its uninstaller could
remove other jobs and keys. **Do not run the old uninstaller.** Existing
copies and schedules keep running independently of this checkout.

1. Inspect `crontab -l` and any previously installed copy of `~/bin/rsync.sh`.
   Preserve unrelated jobs. Review any old keys with the server owner.
2. Move connection settings to SSH config and preview the new command.
   For an old source path without a trailing slash, include its basename in
   the destination if you want to keep that directory level.
3. Use your existing scheduler to replace only the intended entry after
   testing. Set an explicit `PATH` and absolute paths, arrange logging and
   avoid overlapping runs. Include `--apply` only when ready to write.

No keys, logs, schedules or configuration files are installed or removed.
Argument and prerequisite errors exit with 2. Once the transfer starts,
the script returns [rsync's exit status](https://download.samba.org/pub/rsync/rsync.1).

## Tests and licence

Run `sh tests/test.sh` with rsync 3 on your path. The tests use temporary
directories and a local SSH stand-in to connect two real rsync processes.
They require no network or account. Optional linting uses
`shellcheck rsync.sh tests/test.sh`. See [LICENSE](LICENSE) for GPL terms.
