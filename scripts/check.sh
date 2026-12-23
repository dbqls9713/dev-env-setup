#!/usr/bin/env bash
# 다 됐는지 한 번에 본다. 맥에서 돈다. 아무것도 바꾸지 않는다.
# shellcheck disable=SC2016
set -uo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
export SUPPRESS_LABEL_WARNING=True OCI_CLI_SUPPRESS_FILE_PERMISSIONS_WARNING=True
ORCA=/Applications/Orca.app/Contents/Resources/bin/orca
CONFIG=${OCI_CLI_CONFIG_FILE:-$HOME/.oci/config}
TENANCY=$(awk -v p="[${OCI_CLI_PROFILE:-DEFAULT}]" '$0==p{f=1;next} /^\[/{f=0}
  f && /^tenancy[ \t]*=/ {sub(/^[^=]*=[ \t]*/,""); print; exit}' "$CONFIG" 2>/dev/null)

failed=0
check() { # 이름, 기대값, 실제값, 고치는 법
  if [ "$2" = "$3" ]; then
    echo "통과  $1"
  else
    echo "실패  $1 — ${3:-값 없음} (기대: $2). $4"
    failed=$((failed + 1))
  fi
}
vm() { ssh -o BatchMode=yes -o ConnectTimeout=10 dev-vm "$@" </dev/null 2>/dev/null; }
quota() {
  oci limits resource-availability get -c "$TENANCY" --service-name "$1" --limit-name "$2" \
    --availability-domain "$ad" 2>/dev/null | jq -r '.data."effective-quota-value" // "없음"' | sed 's/\.0$//'
}

echo "[돈]"
ad=$(oci iam availability-domain list -c "$TENANCY" 2>/dev/null | jq -r '.data[0].name')
check "무료 A1 한도" "2 / 12" "$(quota compute standard-a1-core-count) / $(quota compute standard-a1-memory-count)" "oracle.sh guard <메일>"
check "유료 VM 막힘" 0 "$(quota compute standard-e4-core-count)" "oracle.sh guard <메일>"
check "디스크 한도(GB)" 200 "$(quota block-storage total-storage-gb)" "oracle.sh guard <메일>"
month=$(date -u +%Y-%m-01T00:00:00Z)
tomorrow=$(date -u -v+1d +%Y-%m-%dT00:00:00Z 2>/dev/null || date -u -d tomorrow +%Y-%m-%dT00:00:00Z)
cost=$(oci usage-api usage-summary request-summarized-usages --tenant-id "$TENANCY" --granularity MONTHLY --query-type COST \
  --group-by '["skuName"]' --time-usage-started "$month" --time-usage-ended "$tomorrow" 2>/dev/null |
  jq -r 'if .data then [.data.items[]? | select((."computed-amount" // 0) > 0) | ."sku-name"] | unique | if length == 0 then "없음" else join(", ") end else "조회 실패" end')
check "이번 달 비용이 붙은 항목" 없음 "${cost:-조회 실패}" "오라클 콘솔 Billing > Cost Analysis에서 확인"

echo "[VM]"
check "ssh dev-vm 접속" ok "$(vm echo ok)" "oracle.sh connect"
check "크기" "2코어 11GB" "$(vm 'echo "$(nproc)코어 $(free -g | awk "/^Mem:/{print \$2}")GB"')" "12GB VM은 11GB로 보이는 것이 정상"
check "Claude 로그인" true "$(vm claude auth status | jq -r .loggedIn)" "VM 터미널에서 claude auth login"
check "GitHub 로그인" ok "$(vm 'gh auth status >/dev/null 2>&1 && echo ok')" "VM 터미널에서 gh auth login"

echo "[연결]"
ip=$(vm tailscale ip -4)
check "맥에서 Tailscale로 VM에 닿음" ok "$([ -n "$ip" ] && nc -z -G 5 "$ip" 6768 2>/dev/null && echo ok)" "맥과 VM의 Tailscale이 같은 계정인지 확인"
check "인터넷에서는 Orca 포트가 막힘" 막힘 "$(pub=$(ssh -G dev-vm | awk '/^hostname /{print $2}'); nc -z -G 5 "$pub" 6768 2>/dev/null && echo 열림 || echo 막힘)" "오라클 보안 목록에서 6768을 닫기"
check "Orca 서버가 재부팅 뒤에도 켜짐" "enabled active yes" \
  "$(vm 'export XDG_RUNTIME_DIR=/run/user/$(id -u); echo $(systemctl --user is-enabled orca-serve) $(systemctl --user is-active orca-serve) $(loginctl show-user $(id -un) -p Linger --value)')" "setup-vm.sh를 다시 돌리기"
status=$("$ORCA" status --environment dev-vm --json 2>/dev/null)
check "맥 Orca에 dev-vm 연결" ready "$(jq -r '.result.runtime.state // empty' <<<"$status")" "CLAUDE.md 8단계"
mac=$("$ORCA" --version 2>/dev/null) server=$(jq -r '.result.runtime.appVersion // empty' <<<"$status")
[ "$mac" = "$server" ] || echo "참고  Orca 버전이 다릅니다 (맥 $mac, VM ${server:-모름}). 이상이 있을 때만 CLAUDE.md 「업데이트」대로 맞추면 됩니다."

echo
if [ $failed = 0 ]; then echo "모두 통과"; else echo "실패 ${failed}개"; exit 1; fi
