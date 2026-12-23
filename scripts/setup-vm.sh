#!/usr/bin/env bash
# 빈 Ubuntu 24.04 VM을 Claude Code + Orca 작업 환경으로 만든다. VM 안에서 돈다.
# 여러 번 돌려도 된다. 이미 된 것은 건너뛰고, Orca 서버만 맥과 같은 버전으로 맞춘다.
#
# 맥에서:  scp scripts/setup-vm.sh dev-vm: && ssh dev-vm 'ORCA_VERSION=<맥 Orca 버전> bash setup-vm.sh'
set -euo pipefail

ORCA_VERSION=${ORCA_VERSION:?맥의 Orca 버전을 넣어 주세요 (예: ORCA_VERSION=1.4.320)}
NODE_MAJOR=${NODE_MAJOR:-26}
TIMEZONE=${TIMEZONE:-Asia/Seoul}
SWAP_SIZE=${SWAP_SIZE:-8G}
SYSTEM_RESERVE_MB=${SYSTEM_RESERVE_MB:-1600}

step() { printf '\n==> %s\n' "$1"; }
# 새 VM은 부팅 직후 자동 업데이트가 apt를 잡고 있다. 실패하지 말고 기다린다.
apt_install() { sudo DEBIAN_FRONTEND=noninteractive NEEDRESTART_SUSPEND=1 apt-get -o DPkg::Lock::Timeout=600 install -y -qq "$@" >/dev/null; }
apt_update() { sudo apt-get -o DPkg::Lock::Timeout=600 update -qq; }

[ "$(id -u)" != 0 ] || { echo "root가 아니라 ubuntu 사용자로 돌려 주세요." >&2; exit 1; }
# shellcheck disable=SC1091
. /etc/os-release
[ "$ID" = ubuntu ] || { echo "Ubuntu가 아닙니다: $PRETTY_NAME" >&2; exit 1; }
case "$(uname -m)" in
  aarch64) ARCH=arm64 ;;
  x86_64) ARCH=x64 ;;
  *) echo "지원하지 않는 CPU입니다: $(uname -m)" >&2; exit 1 ;;
esac

step "기본 도구"
# 목록 잠금에는 Lock::Timeout이 듣지 않는다. 부팅 직후의 자동 업데이트가 끝나기를 기다린다.
sudo systemd-run --quiet --wait -p "After=apt-daily.service apt-daily-upgrade.service" true
apt_update
apt_install git git-lfs curl unzip jq ripgrep fd-find build-essential python3 tmux
sudo timedatectl set-timezone "$TIMEZONE"

step "메모리 (swap $SWAP_SIZE, 사용자 세션 한계)"
# swap이 없으면 메모리가 바닥날 때 VM 전체가 멈춰 ssh 접속도 안 된다.
if [ -z "$(swapon --show=NAME --noheadings)" ]; then
  sudo fallocate -l "$SWAP_SIZE" /swapfile
  sudo chmod 600 /swapfile
  sudo mkswap /swapfile >/dev/null
  sudo swapon /swapfile
fi
if [ -f /swapfile ] && ! grep -q '^/swapfile ' /etc/fstab; then
  echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
fi
# 에이전트가 메모리를 다 써도 ssh로 들어와 수습할 수 있게 시스템 몫을 남긴다.
total_mb=$(($(awk '/^MemTotal:/{print $2}' /proc/meminfo) / 1024))
max_mb=$((total_mb - SYSTEM_RESERVE_MB))
if [ "$max_mb" -gt 2048 ]; then
  sudo mkdir -p "/etc/systemd/system/user@$(id -u).service.d"
  printf '[Service]\nMemoryHigh=%sM\nMemoryMax=%sM\n' "$((max_mb - 1024))" "$max_mb" |
    sudo tee "/etc/systemd/system/user@$(id -u).service.d/50-memory.conf" >/dev/null
  sudo systemctl daemon-reload
fi

step "Node.js $NODE_MAJOR"
if [ "$(node -v 2>/dev/null | sed 's/^v\([0-9]*\).*/\1/')" != "$NODE_MAJOR" ]; then
  sudo install -d -m 0755 /etc/apt/keyrings
  curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key |
    sudo gpg --dearmor --yes -o /etc/apt/keyrings/nodesource.gpg
  sudo chmod a+r /etc/apt/keyrings/nodesource.gpg
  echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_$NODE_MAJOR.x nodistro main" |
    sudo tee /etc/apt/sources.list.d/nodesource.list >/dev/null
  apt_update
  apt_install nodejs
fi

step "GitHub CLI"
if ! command -v gh >/dev/null; then
  sudo install -d -m 0755 /etc/apt/keyrings
  curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg |
    sudo tee /etc/apt/keyrings/githubcli.gpg >/dev/null
  sudo chmod a+r /etc/apt/keyrings/githubcli.gpg
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli.gpg] https://cli.github.com/packages stable main" |
    sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null
  apt_update
  apt_install gh
fi

step "uv (Python)"
[ -x "$HOME/.local/bin/uv" ] || curl -LsSf https://astral.sh/uv/install.sh | sh >/dev/null

step "Claude Code"
[ -x "$HOME/.local/bin/claude" ] || curl -fsSL https://claude.ai/install.sh | bash >/dev/null

step "브라우저 시험 도구 (Playwright)"
command -v playwright >/dev/null || sudo npm install -g --silent playwright
sudo playwright install-deps chromium >/dev/null
playwright install --only-shell chromium >/dev/null

step "Tailscale"
command -v tailscale >/dev/null || curl -fsSL https://tailscale.com/install.sh | sh >/dev/null

step "Orca 서버 $ORCA_VERSION"
dir=/opt/orca-server
if [ "$("$dir/bin/orca-ide" --version 2>/dev/null)" != "$ORCA_VERSION" ]; then
  base=https://github.com/stablyai/orca/releases/download/v$ORCA_VERSION
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  (cd "$tmp" &&
    curl -fsSLO "$base/orca-server-linux-$ARCH.tar.gz" -O "$base/orca-server-sha256sums.txt" &&
    sha256sum --check --ignore-missing --quiet orca-server-sha256sums.txt)
  sudo rm -rf "$dir.new"
  sudo mkdir -p "$dir.new"
  sudo tar -xzf "$tmp/orca-server-linux-$ARCH.tar.gz" -C "$dir.new" --strip-components=1
  sudo rm -rf "$dir.old"
  if [ -d "$dir" ]; then sudo mv "$dir" "$dir.old"; fi
  sudo mv "$dir.new" "$dir"
fi

# systemd 서비스와 'ssh dev-vm <명령>'은 ~/.local/bin을 보지 않는다.
sudo ln -sf "$dir/bin/orca-ide" "$HOME/.local/bin/claude" "$HOME/.local/bin/uv" "$HOME/.local/bin/uvx" /usr/local/bin/

sudo loginctl enable-linger "$(id -un)" # 로그아웃하거나 재부팅해도 서버가 켜져 있게
XDG_RUNTIME_DIR=/run/user/$(id -u)
export XDG_RUNTIME_DIR
# Tailscale 주소는 이때 아직 없고 부팅 때도 늦게 붙을 수 있어서 0.0.0.0으로 연다. 공인 주소에서 오는 접속은 --refuse-public과 VM 방화벽이 막는다.
"$dir/bin/orca-ide" serve service install --port 6768 --bind 0.0.0.0 --refuse-public --command "$dir/bin/orca-ide" >/dev/null
for _ in $(seq 30); do
  running=$("$dir/bin/orca-ide" status --json 2>/dev/null | jq -r '.result.runtime.appVersion // empty') || true
  [ "$running" = "$ORCA_VERSION" ] && break
  sleep 2
done
[ "$running" = "$ORCA_VERSION" ] || { echo "Orca 서버가 $ORCA_VERSION 으로 켜지지 않았습니다. journalctl --user -u orca-serve 를 봐 주세요." >&2; exit 1; }

mkdir -p "$HOME/work"
step "끝"
printf 'node %s, gh %s, uv %s, claude %s, orca %s\n' "$(node -v)" "$(gh --version | awk 'NR==1{print $3}')" \
  "$(uv --version | awk '{print $2}')" "$(claude --version | awk '{print $1}')" "$running"
