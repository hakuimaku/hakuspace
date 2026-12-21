#!/usr/bin/env bash
set -euo pipefail

action=$1
repo=$2
url=https://github.com/hakuimaku/tensey-agent.git
export GIT_TERMINAL_PROMPT=0

fail() { echo "$*" >&2; exit 1; }

check_checkout() {
    [[ -d "$repo/.git" && ! -L "$repo" && ! -L "$repo/.git" ]] &&
        [[ $(git -C "$repo" remote get-url origin) == "$url" ]] &&
        [[ $(git -C "$repo" branch --show-current) == main ]] ||
        fail "Expected the Tensey Agent main checkout at $repo."
    local changes
    changes=$(git -C "$repo" status --porcelain --ignored)
    [[ -z "$changes" ]] || fail "Local files or changes found in $repo. Resolve them first."
}

case "$action" in
    clone)
        [[ ! -L "$repo" ]] || fail "Refusing to clone into a symlink."
        git clone --branch main -- "$url" "$repo"
        ;;
    update)
        check_checkout
        git -C "$repo" pull --ff-only origin main || exit 20
        ;;
    reclone)
        check_checkout
        stage=$(mktemp -d "$repo.tmp.XXXXXXXX")
        trap 'rm -rf -- "$stage/new"; rmdir "$stage" 2>/dev/null || true' EXIT
        git clone --branch main -- "$url" "$stage/new"
        python3 -I -B "$stage/new/src/tensey_agent" config schema >/dev/null ||
            fail "The new source cannot run yet. Kept the current checkout."
        check_checkout
        # Preserve local commits, branches and stashes even in a clean working tree.
        mv -T -- "$repo" "$stage/previous"
        if ! mv -T -- "$stage/new" "$repo"; then
            mv -T -- "$stage/previous" "$repo"
            exit 1
        fi
        echo "Previous checkout saved in $stage/previous"
        ;;
    *) fail "Unknown checkout action." ;;
esac
