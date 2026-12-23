#!/usr/bin/env bash
# 가짜 oci로 oracle.sh의 갈림길을 본다. 오라클 계정도 네트워크도 쓰지 않는다.  bash tests/oracle-test.sh
set -uo pipefail
SCRIPT=$(cd "$(dirname "$0")/.." && pwd)/scripts/oracle.sh
HOME=$(mktemp -d)
export HOME CALLS=$HOME/calls FAKE_BIN=$HOME/.local/bin OCI_CLI_PROFILE=DEFAULT
trap 'rm -rf "$HOME"' EXIT
mkdir -p "$HOME/.oci" "$FAKE_BIN" "$HOME/.ssh"
printf '[DEFAULT]\ntenancy=t-default\n[OTHER]\ntenancy = t-other\n' >"$HOME/.oci/config"
cat >"$FAKE_BIN/oci" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >>"$CALLS"
case "$*" in
  *"region-subscription list"*) echo '{"data":[{"region-name":"home-1","is-home-region":true},{"region-name":"far-2","is-home-region":false}]}' ;;
  *"--region far-2"*) [ -z "${FAR:-}" ] || echo "$FAR" ;;
  *structured-search*) echo '{"data":{"items":[]}}' ;;
  *"instance list "*) [ "${LIST:-}" != fail ] || exit 1; [ -z "${LIST:-}" ] || echo "$LIST" ;;
  *resource-availability*)
    n=0
    case "$*" in *a1-core*) n=2 ;; *a1-memory*) n=12 ;; *storage*) n=200 ;; esac
    echo "{\"data\":{\"effective-quota-value\":$n.0}}" ;;
  *"budget list"* | *"alert-rule list"* | *"quota list"*) ;;
  *list-vnics*) echo '{"data":[{"public-ip":"203.0.113.9"}]}' ;;
  *"instance launch"*)
    [ "$LAUNCH" = ok ] && { echo '{"data":{"id":"new"}}'; exit; }
    printf 'ServiceError:\n{\n "code": "%s",\n "message": "%s"\n}\n' "${LAUNCH%%|*}" "${LAUNCH#*|}" >&2
    exit 1 ;;
  *"vcn list"*) [ "${VCN:-}" != fail ] || exit 1; echo '{"data":[{"id":"vcn"}]}' ;;
  *"route-table get"*) echo '{"data":{"route-rules":[{}]}}' ;;
  *"vcn get"*) echo '{"data":{"default-route-table-id":"rt"}}' ;;
  *"availability-domain list"*) echo '{"data":[{"name":"AD-1"}]}' ;;
  *"image list"*) echo '{"data":[{"id":"img","display-name":"Canonical-Ubuntu-24.04-aarch64"}]}' ;;
  *list*) echo '{"data":[{"id":"x"}]}' ;;
  *) echo '{"data":{"id":"x"}}' ;;
esac
FAKE
chmod +x "$FAKE_BIN/oci"
# 스크립트가 PATH 앞에 Homebrew를 붙이므로, 진짜 oci가 불리지 않게 함수로 가로챈다.
# shellcheck disable=SC2329
{
oci() { "$FAKE_BIN/oci" "$@"; }
osascript() { :; }
launchctl() { :; }
curl() { [ -z "${OFFLINE:-}" ]; }
crontab() { :; }
ssh() { :; }
}
export -f oci curl osascript launchctl crontab ssh

failed=0
t() { # 이름, 기대 끝값, 명령...
  local name=$1 want=$2 got=0
  shift 2
  : >"$CALLS"
  env "$@" >"$HOME/out" 2>&1 || got=$?
  if [ "$got" = "$want" ]; then echo "통과  $name"; else echo "실패  $name (끝값 $got, 기대 $want)"; cat "$HOME/out"; failed=1; fi
}
called() { grep -q -- "$1" "$CALLS" || { echo "실패  └ 불렀어야 함: $1"; failed=1; }; }
not_called() { ! grep -q -- "$1" "$CALLS" || { echo "실패  └ 부르면 안 됨: $1"; failed=1; }; }
B=/bin/bash

t "자리 없음은 다시 시도" 75 LAUNCH="InternalError|Out of host capacity." $B "$SCRIPT" request
called '"ocpus":2,"memoryInGBs":12'
called '--no-retry'
t "받음" 0 LAUNCH=ok $B "$SCRIPT" request
t "이미 있으면 요청하지 않음" 0 LAUNCH=ok LIST='{"data":[{"id":"a","lifecycle-state":"RUNNING"}]}' $B "$SCRIPT" request
not_called 'instance launch'
t "지워진 것은 없는 것으로 봄" 0 LAUNCH=ok LIST='{"data":[{"id":"a","lifecycle-state":"TERMINATED"}]}' $B "$SCRIPT" request
called 'instance launch'
t "VM 목록 조회가 실패하면 요청하지 않음" 1 LAUNCH=ok LIST=fail $B "$SCRIPT" request
not_called 'instance launch'
t "네트워크 조회가 실패하면 새로 만들지 않음" 1 LAUNCH=ok VCN=fail $B "$SCRIPT" request
not_called 'vcn create'
not_called 'instance launch'
t "한도 초과는 멈추고 알림" 1 LAUNCH="QuotaExceeded|over" $B "$SCRIPT" request
t "다른 프로필" 0 LAUNCH=ok OCI_CLI_PROFILE=OTHER $B "$SCRIPT" request
called '-c t-other'
t "너무 잦으면 쉼" 75 LAUNCH="TooManyRequests|slow down" $B "$SCRIPT" request
t "쉬는 동안에는 요청하지 않음" 0 LAUNCH=ok $B "$SCRIPT" loop run
not_called 'instance launch'
rm "$HOME/.dev-env-setup/not-before"
t "반복 요청: 인터넷이 없으면 그냥 넘어감" 0 OFFLINE=1 LAUNCH=ok LIST=fail $B "$SCRIPT" loop run
[ ! -e "$HOME/.dev-env-setup/failures" ] || { echo "실패  └ 실패로 셈"; failed=1; }
t "반복 요청: 한 번 실패로는 멈추지 않음" 0 LAUNCH=ok LIST=fail $B "$SCRIPT" loop run
[ "$(wc -l <"$HOME/.dev-env-setup/failures" | tr -d ' ')" = 1 ] || { echo "실패  └ 실패 횟수를 세지 않음"; failed=1; }
t "반복 요청: 자리 없음이면 실패 횟수를 지움" 0 LAUNCH="InternalError|Out of host capacity." $B "$SCRIPT" loop run
[ ! -e "$HOME/.dev-env-setup/failures" ] || { echo "실패  └ 실패 횟수가 남음"; failed=1; }
t "반복 요청: 받으면 멈춤" 0 LAUNCH=ok $B "$SCRIPT" loop run
grep -q '껐습니다' "$HOME/out" || { echo "실패  └ 멈추지 않음"; failed=1; }
t "한도 걸기" 0 $B "$SCRIPT" guard a@b.co
called 'zero compute-core quotas in tenancy.*set compute-core quota standard-a1-core-count to 2 in tenancy where request.region = home-1'
called 'zero block-storage quota total-storage-gb in tenancy.*total-storage-gb to 200 in tenancy where request.region = home-1'
called 'budget create.*--amount 1 '
called 'alert-rule create.*--threshold 1 --threshold-type ABSOLUTE'
t "프로필이 여러 개면 고르게 함" 1 -u OCI_CLI_PROFILE $B "$SCRIPT" request
not_called .
t "다른 리전에 VM이 있는 계정에는 한도를 걸지 않음" 1 FAR='{"data":{"items":[{"display-name":"web","lifecycle-state":"Running"}]}}' $B "$SCRIPT" guard a@b.co
grep -q '이미 다른 VM.*web' "$HOME/out" || { echo "실패  └ 다른 까닭으로 멈춤"; failed=1; }
not_called 'quota create'
not_called 'quota update'

vm='{"data":[{"id":"a","lifecycle-state":"RUNNING"}]}'
printf 'ServerAliveCountMax 7\nHost old\n  User me\n' >"$HOME/dotfile"
ln -sf "$HOME/dotfile" "$HOME/.ssh/config"
t "접속 설정" 0 LIST="$vm" $B "$SCRIPT" connect
t "접속 설정을 두 번 해도 됨" 0 LIST="$vm" $B "$SCRIPT" connect
[ -L "$HOME/.ssh/config" ] && [ "$(grep -c '^Include' "$HOME/dotfile")" = 1 ] || { echo "실패  └ Include가 한 줄이 아니거나 링크가 깨짐"; failed=1; }
sed "s#~/#$HOME/#" "$HOME/dotfile" >"$HOME/flat"
got=$(command ssh -G -F "$HOME/flat" dev-vm 2>/dev/null | grep -cE '^(hostname 203.0.113.9|user ubuntu|serveralivecountmax 7)$')
old=$(command ssh -G -F "$HOME/flat" old 2>/dev/null | grep -cE '^(hostname old|user me|serveralivecountmax 7)$')
[ "$got$old" = 33 ] || { echo "실패  └ ssh가 읽은 설정이 다름 ($got, $old)"; failed=1; }
echo 'Host x dev-vm' >"$HOME/dotfile"
t "같은 이름이 이미 있으면 멈춤" 1 LIST="$vm" $B "$SCRIPT" connect

[ $failed = 0 ] && echo "모두 통과"
exit $failed
