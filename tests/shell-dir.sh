# Sourced by the runners (tests/run.sh, tests/lock-bed/run.sh): which h2s-shell checkout the
# module's tests run against.
#
# There is no default: H2S_SHELL_DIR must name it. A guessed sibling directory could be the
# checkout the running shell loads from, and a test run must never use that one — the tests
# rely on nobody editing their checkout while they run, and the live one changes under every
# merge. For the same reason the checkout Quickshell starts by default
# (${XDG_CONFIG_HOME:-~/.config}/quickshell/default, where the shell's install.sh puts it) is
# refused, also when H2S_SHELL_DIR reaches it through a symbolic link.

# shell_dir <runner name>: prints the checkout's physical path; on an error prints the reason
# to standard error and returns 2
shell_dir() {
    local runner=$1 resolved live
    if [ -z "${H2S_SHELL_DIR:-}" ]; then
        echo "$runner: H2S_SHELL_DIR is not set: set it to an h2s-shell checkout nobody edits while the tests run (not the one the running shell loads); nothing was run" >&2
        return 2
    fi
    resolved=$(cd "$H2S_SHELL_DIR" 2> /dev/null && pwd -P) \
        || { echo "$runner: H2S_SHELL_DIR=$H2S_SHELL_DIR is not a directory; nothing was run" >&2; return 2; }
    live=$(cd "${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/default" 2> /dev/null && pwd -P) || live=""
    if [ -n "$live" ] && [ "$resolved" = "$live" ]; then
        echo "$runner: H2S_SHELL_DIR=$H2S_SHELL_DIR is the checkout Quickshell runs by default (${XDG_CONFIG_HOME:-~/.config}/quickshell/default -> $live): the tests need a checkout nobody edits while they run; use another one (a git worktree of it); nothing was run" >&2
        return 2
    fi
    printf '%s\n' "$resolved"
}
