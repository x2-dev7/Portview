#!/usr/bin/env bash
# Run as the dedicated portview account. The installed copy lives outside the checkout.
set -euo pipefail
umask 077
export PATH="$HOME/.local/bin:$HOME/.cargo/bin:/usr/local/bin:/usr/bin:/bin"
export GIT_TERMINAL_PROMPT=0
export CARGO_BUILD_JOBS=2
repo="$HOME/Portview"
state="$HOME/.local/state/portview"
mkdir -p "$state"
exec 9>"$state/maintenance.lock"
flock -n 9 || exit 0

run_update() {
    cd "$repo"
    git fetch --prune origin
    if [[ $(git branch --show-current) == main && -z $(git status --porcelain) ]]; then
        git merge --ff-only origin/main
    else
        echo "Skipped local sync: checkout has edits or another branch is active."
    fi
    if [[ $1 == sync ]]; then return; fi

    # Start from the remote main branch even if an interactive Codex session has edits.
    base=$(git rev-parse refs/remotes/origin/main)
    staging=$(mktemp -d "$state/update.XXXXXXXX")
    trap 'rm -rf -- "$staging"' EXIT
    git archive "$base" desktop | tar -xf - -C "$staging"
    (
        cd "$staging/desktop"
        export CARGO_TARGET_DIR="$state/build"
        cargo update
        cargo test --locked
        cargo build --release --locked
    )
    lock=desktop/Cargo.lock
    candidate=$(git hash-object -w -- "$staging/$lock")
    if [[ $candidate == "$(git rev-parse "$base:$lock")" ]]; then
        echo "Already up to date."
        return
    fi
    branch="updates/rust-$(date -u +%G-W%V)"
    last=$(git for-each-ref --sort=-refname --count=1 --format='%(refname)' 'refs/remotes/origin/updates/rust-*')
    if [[ -n $last && $(git rev-parse "$last^" 2>/dev/null || true) == "$base" &&
          $(git rev-parse "$last:$lock" 2>/dev/null || true) == "$candidate" ]]; then
        echo "The same update is already available on $last."
        return
    fi
    # Use a private index so only the tested lockfile can enter the commit.
    export GIT_INDEX_FILE="$staging/index"
    git read-tree "$base"
    git update-index --cacheinfo "100644,$candidate,$lock"
    tree=$(git write-tree)
    commit=$(git commit-tree "$tree" -p "$base" -m 'Update Rust dependencies after Linux tests and build')
    git push origin "$commit:refs/heads/$branch"
}

case "${1:-}" in
    sync|update) ;;
    *) echo "Usage: $0 sync|update" >&2; exit 2 ;;
esac
log="$state/$1.log"
if [[ -f $log ]] && (( $(wc -c < "$log") > 1048576 )); then mv "$log" "$log.previous"; fi
exec >>"$log" 2>&1
echo "[$(date -u +%FT%TZ)] Starting $1"
run_update "$1"
echo "[$(date -u +%FT%TZ)] Finished $1"
