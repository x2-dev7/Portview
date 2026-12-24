#!/usr/bin/env bash
# Two-stage bootstrap for a Debian or Ubuntu VPS. Run from a trusted source checkout.
set -euo pipefail
umask 077
[[ $EUID -eq 0 ]] || { echo "Run the installer as root." >&2; exit 1; }
home_dir=/var/lib/portview
bin=/usr/local/lib/portview
username=portview
repository=git@github.com:x2-dev7/Portview.git
here=$(cd "$(dirname "$0")" && pwd)
as_portview() {
    runuser -u "$username" -- env -i HOME="$home_dir" USER="$username" LOGNAME="$username" \
        PATH="$home_dir/.local/bin:$home_dir/.cargo/bin:/usr/local/bin:/usr/bin:/bin" "$@"
}
check_user() {
    [[ $(id -u "$username") != 0 && $(getent passwd "$username" | cut -d: -f6) == "$home_dir" &&
       -f "$bin/managed-user" ]] || { echo "Expected a dedicated Portview account." >&2; exit 1; }
}

case "${1:-}" in
    prepare)
        if id "$username" >/dev/null 2>&1; then check_user; fi
        apt-get update
        DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
            ca-certificates curl git openssh-client cron util-linux build-essential pkg-config \
            libxkbcommon-dev libwayland-dev libgl1-mesa-dev libx11-dev libxrandr-dev libxi-dev
        install -d -m 755 "$bin"
        if ! id "$username" >/dev/null 2>&1; then
            [[ ! -e $home_dir ]] || { echo "$home_dir already exists." >&2; exit 1; }
            useradd --create-home --user-group --home-dir "$home_dir" --shell /bin/bash "$username"
            touch "$bin/managed-user"
        fi
        check_user
        cd "$home_dir"
        as_portview bash -se <<'SETUP'
set -euo pipefail
umask 077
mkdir -p .ssh .local/bin
chmod 700 .ssh
if [[ ! -f .ssh/id_ed25519 ]]; then
    ssh-keygen -q -t ed25519 -N '' -C portview-vps -f .ssh/id_ed25519
fi
# GitHub's published Ed25519 host key. Reject unexpected keys on unattended fetches.
if ! ssh-keygen -F github.com -f .ssh/known_hosts >/dev/null 2>&1; then
    echo 'github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl' >> .ssh/known_hosts
fi
if ! command -v cargo >/dev/null; then
    curl -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal
fi
if ! command -v codex >/dev/null; then
    curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_NON_INTERACTIVE=1 sh
fi
cargo --version
codex --version
echo "Register this public key as a write-enabled deploy key on x2-dev7/Portview:"
cat .ssh/id_ed25519.pub
SETUP
        ;;
    enable)
        check_user
        install -m 755 "$here/maintain.sh" "$bin/maintain"
        cd "$home_dir"
        as_portview git ls-remote --exit-code "$repository" refs/heads/main >/dev/null
        if [[ ! -e Portview ]]; then as_portview git clone "$repository" Portview; fi
        [[ $(as_portview git -C Portview remote get-url origin) == "$repository" ]]
        [[ $(as_portview git -C Portview remote get-url --push origin) == "$repository" ]]
        as_portview git -C Portview config user.name "Portview VPS"
        as_portview git -C Portview config user.email "portview-vps@localhost"
        as_portview git -C Portview push --dry-run origin HEAD:refs/heads/updates/access-check
        as_portview "$bin/maintain" sync
        as_portview bash -se <<'CRON'
set -euo pipefail
export LC_ALL=C
existing=$(mktemp)
trap 'rm -f "$existing" "$existing.err"' EXIT
if ! crontab -l >"$existing" 2>"$existing.err"; then
    grep -q '^no crontab for ' "$existing.err" || { cat "$existing.err" >&2; exit 1; }
fi
{
    grep -vF '# Portview managed job' "$existing" || [[ $? == 1 ]]
    echo '17 * * * * /usr/local/lib/portview/maintain sync # Portview managed job'
    echo '43 3 * * 0 /usr/local/lib/portview/maintain update # Portview managed job'
} | crontab -
crontab -l | grep -F '# Portview managed job'
CRON
        systemctl enable --now cron
        systemctl is-active cron
        ;;
    *) echo "Usage: $0 prepare|enable" >&2; exit 2 ;;
esac
