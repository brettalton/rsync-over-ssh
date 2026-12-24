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

Clone the repository or use the **Raw** view for `rsync.sh`. If the first line starts with
`<!DOCTYPE html>`, you saved the GitHub page. The script starts with
`#!/bin/sh`. Run `chmod +x rsync.sh` if needed.

## Use it from another project

Call `./rsync.sh` as a command from sh, Bash or zsh. The shebang selects
`/bin/sh`. Avoid sourcing the file because it sets shell options and uses
`exec` to hand the process to rsync.

To use the same copy across projects, install the single file under your
account. Run this from the checkout. Repeating it replaces the installed copy.

```sh
mkdir -p "$HOME/.local/bin"
install -m 755 rsync.sh "$HOME/.local/bin/rsync-over-ssh"
export PATH="$HOME/.local/bin:$PATH"
rsync-over-ssh --help
```

The `PATH` change lasts for this shell session. A build script can call
`"$HOME/.local/bin/rsync-over-ssh"` directly. Relative paths are resolved
from the caller's working directory.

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

## Deploy two assets and recover one file

Suppose a web build produces `dist/app.css`, `dist/app.js` and `dist/app.js.map`.
Only the stylesheet and JavaScript belong on staging. These commands run from
the repository root with `staging` configured as a trusted, non-interactive
SSH alias. Substitute your own test host. Keep the same shell throughout.

### Preview the selection

Create an empty temporary directory on the test host. Only this first `ssh`
command creates a directory. The preview itself copies nothing.

```sh
remote=$( ssh -o BatchMode=yes -o StrictHostKeyChecking=yes staging 'mktemp -d' )
printf '%s\n' app.css app.js |
    ./rsync.sh --files-from - push ./dist staging "$remote"
```

```text
Preview only. Add --apply to write changes.
<f+++++++++ app.css
<f+++++++++ app.js
```

The first line goes to stderr. The two file records go to stdout. `<f`
means a file is going to the remote side. The plus signs mark a new file.
The source map was never selected.

### Publish and save the log

After reviewing the selection, repeat it with `--apply`. Keep a local log
outside the build directory.

```sh
log=$( mktemp )
printf '%s\n' app.css app.js |
    ./rsync.sh --apply --files-from - push ./dist staging "$remote" > "$log"
cat "$log"
```

```text
<f+++++++++ app.css
<f+++++++++ app.js
```

Repeat the same transfer with unchanged files and the command exits with
status 0 and an empty log. Check the exit status before treating an empty
log as success.

### Restore just the stylesheet

Pull into a fresh local directory so the working copy stays intact. `>f`
means the file is arriving from the remote side. `cmp` checks every byte.

```sh
restore=$( mktemp -d )
printf '%s\n' app.css |
    ./rsync.sh --apply --files-from - pull "$restore" staging "$remote"
cmp ./dist/app.css "$restore/app.css" && printf 'Restored copy matches.\n'
```

```text
>f+++++++++ app.css
Restored copy matches.
```

The remote test directory, local log and restored copy are temporary.
Keep them only as long as needed. No step requests deletion.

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
| `--timeout 120` | Stop after 120 seconds of rsync I/O inactivity (1 to 86400) |
| `--exclude-from FILE` | Read rsync exclusion patterns from a local file |
| `--files-from FILE` | Read source-relative paths from a local file, or `-` for stdin |
| `-0`, `--from0` | Read NUL-delimited paths, including names with newlines |
| `--remote-rsync PATH` | Select an absolute remote rsync path such as `/opt/homebrew/bin/rsync` |
| `--help` | Show the argument order and options |

Quote paths containing spaces. Use an SSH alias for IPv6 addresses or
unusual usernames. Remote directories must be literal absolute paths
without wildcards, backslashes, repeated separators or dot segments.
The script refuses the filesystem root. It also refuses a local pull
with deletion into your home directory or its ancestors. It cannot
check remote symlinks or detect a missing source mount. Verify both
endpoints, especially before mirroring an empty directory.

### Select files with a pipe

Pipe **names** relative to the source directory. The files themselves stay
on disk. This previews two files and saves itemized changes separately from
the preview warning and any diagnostics.

```sh
printf '%s\n' 'README.md' 'docs/release notes.txt' |
    ./rsync.sh --files-from - push ./project backup /srv/project > changes.log 2> transfer.log
```

For arbitrary filenames, use NUL separators. Run `find` inside the source
so the names are relative to its root. Keep logs and lists outside the tree.

```sh
( cd ./project && find . -type f -name '*.php' -print0 ) |
    ./rsync.sh --from0 --files-from - push ./project backup /srv/project
```

To review and reuse the same list, save it locally. The example below
previews a pull of two remote files into an existing local directory.

```sh
printf '%s\n' 'README.md' 'docs/release notes.txt' > selected.txt
./rsync.sh --files-from selected.txt pull ./restore backup /srv/project
```

Add `--apply` only after checking the preview. An empty list selects
nothing. List individual files for precise selection. A directory name
creates its directory entry, and a name ending in `/` includes its immediate
contents. List mode leaves recursion off and refuses `--delete`. The wrapper
also refuses `--from0` with `--exclude-from` because rsync would change how
the exclusion file is read. See [rsync file lists](https://download.samba.org/pub/rsync/rsync.1#opt--files-from).

### Run unattended

SSH uses batch mode, a 15-second connection timeout and server keepalives.
Use `--timeout` to limit stalled rsync I/O. This is an inactivity limit,
so a transfer that keeps moving can run longer. Without `--files-from -`,
the script leaves the caller's stdin alone, including inside a `while read` loop.

```sh
umask 077
./rsync.sh --timeout 120 push ./project backup /srv/project > changes.log 2> transfer.log
```

Both a successful preview and a successful copy exit with 0. An unchanged
destination normally leaves `changes.log` empty. The log is for reading,
since rsync escapes some characters in filenames. For scripts, check the
exit status before consuming the log. A pipeline ending in `tee` or `grep`
can hide earlier failures. Use redirection, or `pipefail` in shells that
support it. When generating lists in a job, check the producer's status
before applying a saved list.

### Mirroring and exclusions

```sh
./rsync.sh --delete --exclude-from excludes.txt push ./build deploy@example.org /srv/site
```

Review every deletion before adding `--apply`. An empty source can clear
the destination. Exclusions normally protect matching destination files
from deletion. A preview contacts the host and reads metadata. The file
list can change between preview and execution.

Full directory transfers use `-rlpt` for recursion, symlinks, permissions and times.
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
They require no network or account. The tests include the asset selection,
repeat deployment and recovery example. Optional linting uses
`shellcheck rsync.sh tests/test.sh`.

Run `TEST_SHELL=/bin/zsh /bin/zsh tests/test.sh` to exercise both the test
harness and the transfer script in zsh. The installed command also runs
through its own shebang.

[GitHub Actions](https://github.com/brettalton/rsync-over-ssh/actions/workflows/test.yml) checks macOS and Linux,
including the rsync packages shipped with Ubuntu 26.04 LTS and 26.10 on
x86-64 and ARM64. See [LICENSE](LICENSE) for GPL terms.
