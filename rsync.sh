#!/bin/sh
# Copyright (C) 2008-2010 Brett Alton
#
# SPDX-License-Identifier: GPL-3.0-or-later
#

set -eu

usage()
{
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

fail()
{
    printf 'rsync.sh: %s\n' "$1" >&2
    exit 2
}

# The port will become part of the SSH command. Allow decimal digits only.
#
validate_port()
{

    case $1 in
        ''|0*|*[!0-9]*|??????*)
            fail 'Port must be 1 to 65535 without leading zeros.'
            ;;
    esac

    [ "$1" -le 65535 ] || fail 'Port must be 1 to 65535.'
}

# The remote shell interprets --rsync-path even with protected file arguments.
#
validate_executable()
{

    case $1 in
        *[!a-zA-Z0-9_./+-]*)
            fail 'Use a simple absolute remote executable path.'
            ;;
        /*/rsync|/rsync)
            ;;
        *)
            fail 'Expected an absolute path ending in /rsync.'
            ;;
    esac
}

# Parse options once. Later steps share these values without rebuilding a command line.
#
parse_arguments()
{
    mode=--dry-run
    mode_given=no
    delete=no
    port=
    exclude=
    remote_rsync=rsync

    while [ "$#" -gt 0 ]
    do

        case $1 in
            -h|--help)
                usage
                exit 0
                ;;
            --dry-run|--apply)
                [ "$mode_given" = no ] || fail 'Choose one of --dry-run or --apply.'
                mode=$1
                mode_given=yes
                ;;
            --delete)
                delete=yes
                ;;
            --port)
                shift
                validate_port "${1-}"
                port=$1
                ;;
            --exclude-from)
                shift
                exclude=${1-}
                [ -f "$exclude" ] && [ -r "$exclude" ] || fail 'Expected a readable exclude file.'
                ;;
            --remote-rsync)
                shift
                validate_executable "${1-}"
                remote_rsync=$1
                ;;
            install|uninstall|run)
                fail 'Legacy commands retired. See README.md for migration. Nothing changed.'
                ;;
            push|pull)
                break
                ;;
            *)
                fail 'Unknown option or direction. Try --help.'
                ;;
        esac

        shift
    done

    # Keep the local directory first for both directions.
    #
    [ "$#" -eq 4 ] || fail 'Expected push|pull LOCAL_DIR [USER@]HOST /REMOTE_DIR. Try --help.'
    direction=$1
    local_dir=$2
    target=$3
    remote_dir=$4
}

# Only an optional user and a host belong here. Colons would change rsync's path syntax.
#
validate_target()
{

    case $target in
        *@*)
            user=${target%%@*}

            case $user in
                ''|-*|*[!a-zA-Z0-9_.-]*)
                    fail 'Invalid SSH user.'
                    ;;
            esac
            ;;
    esac

    host=${target#*@}

    case $host in
        ''|-*|*[!a-zA-Z0-9_.-]*)
            fail 'Use a hostname or an SSH config alias.'
            ;;
    esac
}

# Called inside command substitution so changing directory stays in the subshell.
#
resolve_dir()
{

    if ! CDPATH='' cd -P "$1"
    then

        return 1
    fi

    # Reject control characters before command substitution trims trailing newlines.
    #

    case $PWD in
        *[[:cntrl:]]*)

            return 1
            ;;
    esac

    pwd -P
}

validate_local_dir()
{
    [ -d "$local_dir" ] || fail 'The local directory must already exist.'

    # Prefix relative paths so a leading dash cannot be mistaken for a cd option.
    #

    case $local_dir in
        /*)
            ;;
        *)
            local_dir=./$local_dir
            ;;
    esac

    # Resolve symlinks before checking whether a destination is safe to prune.
    #
    local_dir=$( resolve_dir "$local_dir" ) || fail 'Cannot resolve local directory.'

    case $local_dir in
        ''|/|//)
            fail 'Refusing the filesystem root.'
            ;;
    esac

    if [ "$direction" = pull ] && [ "$delete" = yes ]
    then
        [ -n "${HOME:-}" ] || fail 'Set HOME before pruning a local destination.'
        home_dir=$( resolve_dir "$HOME" ) || fail 'Cannot resolve the home directory.'

        case $home_dir/ in
            "$local_dir"/*)
                fail 'Refusing to prune the home directory or a parent.'
                ;;
        esac
    fi
}

# Protected arguments prevent shell splitting, but rsync still expands remote globs.
#
validate_remote_dir()
{
    remote_dir=${remote_dir%/}
    [ -n "$remote_dir" ] || fail 'Refusing an empty remote path or the filesystem root.'

    case $remote_dir/ in
        */./*|*/../*|*//*|*'*'*|*'?'*|*'['*|*']'*|*\\*)
            fail 'Use a literal remote directory without dot segments or globs.'
            ;;
        /*)
            ;;
        *)
            fail 'Remote directory must be absolute.'
            ;;
    esac
}

# Check the capability directly. Some macOS systems ship an incompatible rsync.
#
check_dependencies()
{
    command -v ssh > /dev/null 2>&1 || fail 'OpenSSH is required.'
    command -v rsync > /dev/null 2>&1 || fail 'Install rsync 3 or newer.'

    rsync -s --version > /dev/null 2>&1 ||
        fail 'Use rsync 3 with protected arguments. On macOS put Homebrew rsync first in PATH.'
}

transfer()
{
    # Leave identity selection to SSH config. Never prompt or forward credentials.
    #
    transport='ssh -o BatchMode=yes -o StrictHostKeyChecking=yes'
    transport="$transport -o ForwardAgent=no -o ClearAllForwardings=yes -o ConnectTimeout=15"

    if [ -n "$port" ]
    then
        transport="$transport -p $port"
    fi

    # Build one argument at a time so spaces in a path stay inside that argument.
    #
    set -- -rlpt -s --itemize-changes --rsh="$transport" --rsync-path="$remote_rsync"

    if [ -n "$exclude" ]
    then
        set -- "$@" --exclude-from="$exclude"
    fi

    if [ "$delete" = yes ]
    then
        set -- "$@" --delete-delay
    fi

    # A deletion preview must use the same filters and direction as the real transfer.
    #

    if [ "$mode" != --apply ]
    then
        printf '%s\n' 'Preview only. Add --apply to write changes.' >&2
        set -- "$@" --dry-run
    fi

    # Trailing slashes select directory contents. exec preserves rsync's exit status.
    #
    remote="$target:$remote_dir/"

    case $direction in
        push)
            exec rsync "$@" -- "$local_dir/" "$remote"
            ;;
        pull)
            exec rsync "$@" -- "$remote" "$local_dir/"
            ;;
    esac
}

main()
{
    parse_arguments "$@"

    case $local_dir$remote_dir in
        *[[:cntrl:]]*)
            fail 'Control characters in paths are unsupported.'
            ;;
    esac

    validate_local_dir
    validate_target
    validate_remote_dir
    check_dependencies

    transfer
}

main "$@"
