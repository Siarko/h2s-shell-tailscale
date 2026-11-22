# Sourced by the runners (tests/run.sh, tests/lock-bed/run.sh): which h2s-shell checkout the
# module's tests run against.
#
# There is no default: H2S_SHELL_DIR must name it. A guessed sibling directory could be the
# checkout the running shell loads from, and a test run must never use that one — the tests
# rely on nobody editing their checkout while they run, and the live one changes under every
# merge. Refused, also when H2S_SHELL_DIR reaches them through a symbolic link:
#   - the checkout Quickshell starts by default (${XDG_CONFIG_HOME:-~/.config}/quickshell/default,
#     where the shell's install.sh puts it);
#   - the directory of a running Quickshell instance (`qs list --all`, its "Config path"): a
#     session's own H2S_SHELL_DIR is also what the shell's launcher reads to pick the live
#     checkout, so the variable alone does not tell a test tree from the live one.
# What cannot be checked (no home directory, a listing that fails) is refused too.

# physical_dir <path>: the directory's physical path, or a failure (CDPATH emptied: with it
# set, cd prints the directory it found and may find another one)
physical_dir() { (CDPATH='' cd -- "$1" 2> /dev/null && pwd -P); }

# shell_dir <runner name>: prints the checkout's physical path; on an error prints the reason
# to standard error and returns 2
shell_dir() {
    local runner=$1 resolved config_home live lister listing config_path instance_dir
    local advice="use another checkout nobody edits while the tests run (a git worktree of it); nothing was run"
    if [ -z "${H2S_SHELL_DIR:-}" ]; then
        echo "$runner: H2S_SHELL_DIR is not set: set it to an h2s-shell checkout nobody edits while the tests run (not the one the running shell loads); nothing was run" >&2
        return 2
    fi
    resolved=$(physical_dir "$H2S_SHELL_DIR") \
        || { echo "$runner: H2S_SHELL_DIR=$H2S_SHELL_DIR is not a directory; nothing was run" >&2; return 2; }

    config_home=${XDG_CONFIG_HOME:-}
    if [ -z "$config_home" ]; then
        [ -n "${HOME:-}" ] || { echo "$runner: neither XDG_CONFIG_HOME nor HOME is set: cannot tell whether H2S_SHELL_DIR is the checkout Quickshell runs by default; nothing was run" >&2; return 2; }
        config_home=$HOME/.config
    fi
    live=$(physical_dir "$config_home/quickshell/default") || live=""
    if [ -n "$live" ] && [ "$resolved" = "$live" ]; then
        echo "$runner: H2S_SHELL_DIR=$H2S_SHELL_DIR is the checkout Quickshell runs by default ($config_home/quickshell/default -> $live): $advice" >&2
        return 2
    fi

    # No Quickshell on PATH: no instance of it to list
    lister=$(command -v qs || command -v quickshell) || lister=""
    if [ -n "$lister" ]; then
        listing=$("$lister" list --all 2> /dev/null) \
            || { echo "$runner: '$lister list --all' failed: cannot tell whether H2S_SHELL_DIR is a running shell's checkout; nothing was run" >&2; return 2; }
        while IFS= read -r config_path; do
            # An instance whose directory is gone cannot be the one named
            instance_dir=$(physical_dir "$(dirname -- "$config_path")") || continue
            if [ "$resolved" = "$instance_dir" ]; then
                echo "$runner: H2S_SHELL_DIR=$H2S_SHELL_DIR is the checkout of a running Quickshell instance ($config_path): $advice" >&2
                return 2
            fi
        done < <(sed -n 's/^ *Config path: //p' <<< "$listing")
    fi
    printf '%s\n' "$resolved"
}
