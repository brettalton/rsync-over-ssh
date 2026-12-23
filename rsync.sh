#!/bin/sh
# Copyright (C) 2008-2010 Brett Alton
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu

usage() {
    cat <<'EOF'
Usage: ./rsync.sh [options] push|pull LOCAL_DIR [USER@]HOST /REMOTE_DIR

  push                 Copy local directory contents to the remote directory
  pull                 Copy remote directory contents to the local directory
  --dry-run            Preview changes (default)
  --apply              Make the changes, including replacing changed files
  --delete             Also remove destination-only files (preview first)
  --port N             Override the SSH port configured for this host
  --exclude-from FILE  Read rsync exclude patterns from a local file
  --remote-rsync PATH  Absolute path to the remote rsync executable
  -h, --help           Show this help

Use an existing local directory and an SSH host with a verified host key.
EOF
}

fail() {
    printf 'rsync.sh: %s\n' "$1" >&2
    exit 2
}

mode=
delete=no
port=
exclude=
remote_rsync=rsync
while [ "$#" -gt 0 ]; do
    case $1 in
        -h|--help) usage; exit 0 ;;
        --dry-run|--apply)
            [ -z "$mode" ] || fail 'Choose one of --dry-run or --apply.'
            mode=$1 ;;
        --delete) delete=yes ;;
        --port)
            shift
            case ${1-} in
                ''|0*|*[!0-9]*|??????*) fail 'Port must be 1 to 65535 without leading zeros.' ;;
            esac
            [ "$1" -le 65535 ] || fail 'Port must be 1 to 65535.'
            port=$1 ;;
        --exclude-from)
            shift
            [ -f "${1-}" ] && [ -r "$1" ] || fail 'Expected a readable exclude file.'
            exclude=$1 ;;
        --remote-rsync)
            shift
            # rsync passes this option through the remote shell, even with -s.
            case ${1-} in
                *[!a-zA-Z0-9_./+-]*) fail 'Use a simple absolute remote executable path.' ;;
                /*/rsync|/rsync) remote_rsync=$1 ;;
                *) fail 'Expected an absolute path ending in /rsync.' ;;
            esac ;;
        install|uninstall|run)
            fail 'Legacy commands retired. See README.md for migration. Nothing changed.' ;;
        push|pull) break ;;
        *) fail 'Unknown option or direction. Try --help.' ;;
    esac
    shift
done
[ "$#" -eq 4 ] || fail 'Expected push|pull LOCAL_DIR [USER@]HOST /REMOTE_DIR. Try --help.'
direction=$1
local_dir=$2
target=$3
remote_dir=$4

# Local paths are made absolute so neither a colon nor a dash can select a
# remote endpoint or an option. Resolve symlinks before checking the root.
[ -d "$local_dir" ] || fail 'The local directory must already exist.'
case $local_dir in /*) ;; *) local_dir=./$local_dir ;; esac
case $local_dir$remote_dir in *[[:cntrl:]]*) fail 'Control characters in paths are unsupported.' ;; esac
resolve_dir() {
    CDPATH='' cd -P "$1" || return 1
    # Reject control characters before command substitution trims newlines.
    case $PWD in *[[:cntrl:]]*) return 1 ;; esac
    pwd -P
}
local_dir=$(resolve_dir "$local_dir") || fail 'Cannot resolve local directory.'
case $local_dir in ''|/|//) fail 'Refusing the filesystem root.' ;; esac
if [ "$direction" = pull ] && [ "$delete" = yes ]; then
    [ -n "${HOME:-}" ] || fail 'Set HOME before pruning a local destination.'
    home_dir=$(resolve_dir "$HOME") || fail 'Cannot resolve the home directory.'
    case $home_dir/ in "$local_dir"/*) fail 'Refusing to prune the home directory or a parent.' ;; esac
fi

case $target in
    *@*)
        user=${target%%@*}
        case $user in ''|-*|*[!a-zA-Z0-9_.-]*) fail 'Invalid SSH user.' ;; esac ;;
esac
host=${target#*@}
case $host in ''|-*|*[!a-zA-Z0-9_.-]*) fail 'Use a hostname or an SSH config alias.' ;; esac
# Even with protected arguments, rsync expands wildcards on a remote source.
remote_dir=${remote_dir%/}
[ -n "$remote_dir" ] || fail 'Refusing an empty remote path or the filesystem root.'
case $remote_dir/ in
    */./*|*/../*|*//*|*'*'*|*'?'*|*'['*|*']'*|*\\*) fail 'Use a literal remote directory without dot segments or globs.' ;;
    /*) ;;
    *) fail 'Remote directory must be absolute.' ;;
esac

command -v ssh >/dev/null 2>&1 || fail 'OpenSSH is required.'
command -v rsync >/dev/null 2>&1 || fail 'Install rsync 3 or newer.'
rsync -s --version >/dev/null 2>&1 ||
    fail 'Use rsync 3 with protected arguments. On macOS put Homebrew rsync first in PATH.'

# Only a validated decimal port enters the shell command. The host, path
# and user stay separate arguments. Honour SSH config for identity selection.
transport='ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o ForwardAgent=no -o ClearAllForwardings=yes -o ConnectTimeout=15'
if [ -n "$port" ]; then
    transport="$transport -p $port"
fi
set -- -rlpt -s --itemize-changes --rsh="$transport" --rsync-path="$remote_rsync"
if [ -n "$exclude" ]; then set -- "$@" --exclude-from="$exclude"; fi
if [ "$delete" = yes ]; then set -- "$@" --delete-delay; fi
if [ "$mode" != --apply ]; then
    printf '%s\n' 'Preview only. Add --apply to write changes.' >&2
    set -- "$@" --dry-run
fi

remote="$target:$remote_dir/"
case $direction in
    push) exec rsync "$@" -- "$local_dir/" "$remote" ;;
    pull) exec rsync "$@" -- "$remote" "$local_dir/" ;;
esac
