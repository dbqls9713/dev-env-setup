#!/usr/bin/env bash
# 오라클 무료 VM을 받는다. 맥 기본 bash 3.2와 리눅스에서 돈다. 여러 번 돌려도 된다.
#
#   oracle.sh guard <메일>     무료 한도를 넘는 VM·디스크를 못 만들게 막고, 비용 알림 메일을 건다
#   oracle.sh request          VM을 한 번 요청한다 (끝값 0 받음, 75 자리 없음, 1 고쳐야 함)
#   oracle.sh loop start       2분마다 저절로 요청한다. 받으면 스스로 멈춘다
#   oracle.sh loop status|stop
#   oracle.sh connect          받은 VM에 `ssh dev-vm`으로 접속되게 한다
#
# 맥에서 며칠 돌려도 안 될 때만: guard <메일> --allow-micro, request micro (CLAUDE.md 「며칠째 자리가 없을 때」)
set -euo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH"
export SUPPRESS_LABEL_WARNING=True OCI_CLI_SUPPRESS_FILE_PERMISSIONS_WARNING=True

NAME=dev-vm
OCPUS=2 MEMORY_GB=12 DISK_GB=150   # 무료 한도: 2 OCPU, 12GB, 디스크 합계 200GB. 남긴 50GB는 작은 VM 몫이다.
INTERVAL=${INTERVAL:-120}          # 반복 요청 간격(초)
COOLDOWN=${COOLDOWN:-1800}         # 너무 자주 요청했다고 거절당하면 쉬는 시간(초)
POLICY=free-tier-only
NETWORK=dev-env
STATE=$HOME/.dev-env-setup
LABEL=dev-env-setup.request-vm
SELF=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
CONFIG=${OCI_CLI_CONFIG_FILE:-$HOME/.oci/config}

die() { echo "오류: $*" >&2; exit 1; }
log() { mkdir -p "$STATE"; echo "$(date '+%F %T') $*" | tee -a "$STATE/request.log"; }
notify() {
  if [ "$(uname)" = Darwin ]; then
    osascript -e "display notification \"$1\" with title \"dev-env-setup\" sound name \"Glass\"" || true
  fi
}
# 목록이 비면 oci가 아무것도 찍지 않는다. 조회가 실패하면 set -e로 멈춰서, 있는데 또 만드는 일이 없다.
first_id() { jq -r '.data[0].id // empty'; }

command -v oci >/dev/null || die "oci가 없습니다. brew install oci-cli"
command -v jq >/dev/null || die "jq가 없습니다. brew install jq"
[ -f "$CONFIG" ] || die "$CONFIG 가 없습니다. 먼저 oci setup bootstrap 으로 로그인해 주세요."
[ -n "${OCI_CLI_PROFILE:-}" ] || [ "$(grep -c '^\[' "$CONFIG")" = 1 ] ||
  die "오라클 프로필이 여러 개입니다. 명령 앞에 OCI_CLI_PROFILE=<이름>을 붙여 주세요."
TENANCY=$(awk -v p="[${OCI_CLI_PROFILE:-DEFAULT}]" '$0==p{f=1;next} /^\[/{f=0}
  f && /^tenancy[ \t]*=/ {sub(/^[^=]*=[ \t]*/,""); print; exit}' "$CONFIG")
[ -n "$TENANCY" ] || die "$CONFIG 에서 tenancy를 못 읽었습니다."

guard() {
  local email=$1 micro=0 id statements others="" regions region home
  [ "${2:-}" = --allow-micro ] && micro=1
  # 이미 쓰는 VM이 있는 계정에 이 한도를 걸면 그 VM을 다시 만들거나 키울 수 없게 된다.
  regions=$(oci iam region-subscription list)
  home=$(jq -r '.data[] | select(."is-home-region") | ."region-name"' <<<"$regions")
  [ -n "$home" ] || die "홈 리전을 못 찾았습니다."
  for region in $(jq -r '.data[]."region-name"' <<<"$regions"); do
    others+=$(oci search resource structured-search --region "$region" --limit 1000 --query-text "query instance resources" |
      jq -r --arg n "$NAME" '.data.items[]? | select((."lifecycle-state" | test("TERMINAT"; "i") | not)
        and (."display-name" | startswith($n) | not)) | ."display-name" + " "')
  done
  [ -z "$others" ] || die "이미 다른 VM이 있는 계정입니다: $others. 한도를 걸지 않고 멈춥니다."
  # 뒤 줄이 앞줄을 덮는다. 전부 0으로 막은 다음 무료분만 연다. 무료 한도는 홈 리전에만 있다.
  export OCI_CLI_REGION=$home
  statements=$(jq -nc --arg a1 "$OCPUS" --arg mem "$MEMORY_GB" --arg micro "$micro" --arg home "where request.region = $home" '[
    "zero compute-core quotas in tenancy",
    "zero compute-memory quotas in tenancy",
    "set compute-core quota standard-a1-core-count to \($a1) in tenancy \($home)",
    "set compute-core quota standard-a1-core-regional-count to \($a1) in tenancy \($home)",
    "set compute-memory quota standard-a1-memory-count to \($mem) in tenancy \($home)",
    "set compute-memory quota standard-a1-memory-regional-count to \($mem) in tenancy \($home)",
    "set compute-core quota standard-e2-micro-core-count to \($micro) in tenancy \($home)",
    "zero block-storage quota total-storage-gb in tenancy",
    "set block-storage quota total-storage-gb to 200 in tenancy \($home)"]')
  id=$(oci limits quota list -c "$TENANCY" --name "$POLICY" --all | first_id)
  if [ -n "$id" ]; then
    oci limits quota update --quota-id "$id" --statements "$statements" --force >/dev/null
  else
    oci limits quota create -c "$TENANCY" --name "$POLICY" --statements "$statements" \
      --description "Block VMs and disks beyond the Always Free allowance" >/dev/null
  fi
  echo "한도 정책을 저장했습니다."

  id=$(oci budgets budget budget list -c "$TENANCY" --target-type ALL --all | jq -r --arg t "$TENANCY" '[.data[]? | select((.targets // []) | index($t)) | .id][0] // empty')
  if [ -z "$id" ]; then
    id=$(oci budgets budget budget create -c "$TENANCY" --target-type COMPARTMENT --targets "[\"$TENANCY\"]" \
      --amount 1 --reset-period MONTHLY --display-name "$POLICY" | jq -r .data.id)
  fi
  if [ -z "$(oci budgets budget alert-rule list --budget-id "$id" --all | jq -r --arg e "$email" \
    '.data[]? | select(."display-name" == "any-cost" and (.recipients | contains($e))) | .id')" ]; then
    oci budgets budget alert-rule create --budget-id "$id" --type ACTUAL --threshold 1 --threshold-type ABSOLUTE \
      --recipients "$email" --display-name any-cost --message "Oracle Cloud is charging for something" >/dev/null
  fi
  echo "이번 달 비용이 1(계정 통화 기준)을 넘으면 $email 로 메일이 옵니다. 2~3일 늦을 수 있습니다."
  echo "한도가 적용되기를 기다립니다 (길면 10분)."
  check_quota "$micro"
}

effective_quota() { # 서비스, 한도 이름
  oci limits resource-availability get -c "$TENANCY" --service-name "$1" --limit-name "$2" \
    --availability-domain "$(first_ad)" | jq -r '.data."effective-quota-value" // "없음"'
}
first_ad() { oci iam availability-domain list -c "$TENANCY" | jq -r '.data[0].name'; }

check_quota() {
  local want="$OCPUS $MEMORY_GB $1 0 200" got=""
  for _ in $(seq 60); do
    got=$(printf '%s %s %s %s %s' "$(effective_quota compute standard-a1-core-count)" \
      "$(effective_quota compute standard-a1-memory-count)" \
      "$(effective_quota compute standard-e2-micro-core-count)" \
      "$(effective_quota compute standard-e4-core-count)" \
      "$(effective_quota block-storage total-storage-gb)" | sed 's/\.0//g')
    [ "$got" = "$want" ] && { echo "한도 적용 확인: A1 ${OCPUS} OCPU / ${MEMORY_GB}GB, 디스크 200GB, 다른 VM 0"; return; }
    sleep 10
  done
  die "한도가 적용되지 않았습니다 (기대 $want, 실제 $got). 유료 전환을 하지 마세요."
}

SUBNET=
ensure_network() { # SUBNET을 채운다. $(...)로 부르면 bash가 set -e를 꺼서, 조회 실패 때 망을 또 만든다
  local vcn igw table
  vcn=$(oci network vcn list -c "$TENANCY" --display-name "$NETWORK" --lifecycle-state AVAILABLE --all | first_id)
  [ -n "$vcn" ] || vcn=$(oci network vcn create -c "$TENANCY" --display-name "$NETWORK" --dns-label devenv \
    --cidr-blocks '["10.0.0.0/16"]' --wait-for-state AVAILABLE | jq -r .data.id)
  igw=$(oci network internet-gateway list -c "$TENANCY" --vcn-id "$vcn" --all | first_id)
  [ -n "$igw" ] || igw=$(oci network internet-gateway create -c "$TENANCY" --vcn-id "$vcn" --is-enabled true \
    --display-name "$NETWORK" --wait-for-state AVAILABLE | jq -r .data.id)
  table=$(oci network vcn get --vcn-id "$vcn" | jq -r '.data."default-route-table-id"')
  if [ "$(oci network route-table get --rt-id "$table" | jq '.data."route-rules" | length')" = 0 ]; then
    oci network route-table update --rt-id "$table" --force --route-rules \
      "[{\"destination\":\"0.0.0.0/0\",\"destinationType\":\"CIDR_BLOCK\",\"networkEntityId\":\"$igw\"}]" >/dev/null
  fi
  SUBNET=$(oci network subnet list -c "$TENANCY" --vcn-id "$vcn" --display-name "$NETWORK" --lifecycle-state AVAILABLE --all | first_id)
  [ -n "$SUBNET" ] || SUBNET=$(oci network subnet create -c "$TENANCY" --vcn-id "$vcn" --display-name "$NETWORK" \
    --dns-label devenv --cidr-block 10.0.0.0/24 --wait-for-state AVAILABLE | jq -r .data.id)
}

instance_id() { # 이름. 지워졌거나 지워지는 중인 것은 뺀다
  oci compute instance list -c "$TENANCY" --display-name "$1" --all |
    jq -r '[.data[]? | select(."lifecycle-state" | test("TERMINAT") | not) | .id][0] // empty'
}

request() {
  local name=$NAME shape=VM.Standard.A1.Flex disk=$DISK_GB id image ad out
  local config=(--shape-config "{\"ocpus\":$OCPUS,\"memoryInGBs\":$MEMORY_GB}")
  if [ "${1:-}" = micro ]; then name=dev-vm-micro shape=VM.Standard.E2.1.Micro disk=50 config=(); fi

  id=$(instance_id "$name")
  if [ -n "$id" ]; then log "$name 이 이미 있습니다."; return 0; fi

  [ -f "$HOME/.ssh/$NAME.pub" ] || {
    mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
    ssh-keygen -q -t ed25519 -N '' -C "$NAME" -f "$HOME/.ssh/$NAME"
  }
  image=$(oci compute image list -c "$TENANCY" --operating-system "Canonical Ubuntu" --operating-system-version 24.04 \
    --shape "$shape" --sort-by TIMECREATED --sort-order DESC --all |
    jq -r '[.data[]? | select(."display-name" | test("Minimal|GPU") | not) | .id][0] // empty')
  [ -n "$image" ] || die "$shape 용 Ubuntu 24.04 이미지를 못 찾았습니다."
  ensure_network

  for ad in $(oci iam availability-domain list -c "$TENANCY" | jq -r '.data[].name'); do
    # 자체 재시도를 끄지 않으면 한 번에 여러 번 요청해서 거절(429)당한다.
    if out=$(oci --no-retry compute instance launch -c "$TENANCY" --availability-domain "$ad" --display-name "$name" \
      --shape "$shape" ${config[@]+"${config[@]}"} --image-id "$image" --subnet-id "$SUBNET" --assign-public-ip true \
      --boot-volume-size-in-gbs "$disk" --ssh-authorized-keys-file "$HOME/.ssh/$NAME.pub" 2>&1); then
      log "VM을 받았습니다: $name"
      return 0
    fi
    case "$out" in
      *"Out of host capacity"* | *"Out of capacity"*) log "자리 없음 ($ad)" ;;
      *TooManyRequests*)
        log "너무 자주 요청해서 거절됨. $((COOLDOWN / 60))분 쉽니다."
        echo $(($(date +%s) + COOLDOWN)) >"$STATE/not-before"
        return 75
        ;;
      *InternalError* | *ServiceUnavailable* | *"timed out"* | *ConnectionError* | *RequestException*)
        log "오라클 쪽 일시 오류 ($ad)"
        ;;
      *)
        log "요청이 거절됨. 고쳐야 합니다:"
        echo "$out" | grep -E '"(code|message)"' | tee -a "$STATE/request.log" || echo "$out" | tail -5
        return 1
        ;;
    esac
  done
  return 75
}

loop() {
  local plist=$HOME/Library/LaunchAgents/$LABEL.plist rc=0
  case "${1:-}" in
    start)
      mkdir -p "$STATE"
      rm -f "$STATE/not-before"
      if [ "$(uname)" = Darwin ]; then
        case "$SELF" in "$HOME"/Documents/* | "$HOME"/Desktop/* | "$HOME"/Downloads/*)
          die "맥이 이 폴더의 자동 실행을 막습니다. 레포를 홈 폴더 바로 아래로 옮겨 주세요." ;;
        esac
        mkdir -p "$(dirname "$plist")"
        cat >"$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$LABEL</string>
<key>ProgramArguments</key><array><string>/bin/bash</string><string>$SELF</string><string>loop</string><string>run</string></array>
<key>StartInterval</key><integer>$INTERVAL</integer>
<key>RunAtLoad</key><true/>
<key>EnvironmentVariables</key><dict><key>OCI_CLI_PROFILE</key><string>${OCI_CLI_PROFILE:-DEFAULT}</string></dict>
<key>StandardErrorPath</key><string>$STATE/error.log</string>
</dict></plist>
PLIST
        launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
        launchctl bootstrap "gui/$(id -u)" "$plist"
      else
        (crontab -l 2>/dev/null | grep -vF "$SELF" || true
          echo "*/$(((INTERVAL + 59) / 60)) * * * * OCI_CLI_PROFILE=${OCI_CLI_PROFILE:-DEFAULT} flock -n $STATE/lock /bin/bash $SELF loop run >/dev/null 2>>$STATE/error.log") | crontab -
      fi
      echo "반복 요청을 켰습니다. 맥이 깨어 있을 때만 돕니다. 기록: $STATE/request.log"
      ;;
    run)
      if [ "$(date +%s)" -lt "$(cat "$STATE/not-before" 2>/dev/null || echo 0)" ]; then return 0; fi
      curl -s -m 10 -o /dev/null https://cloud.oracle.com || return 0 # 인터넷이 없는 동안은 실패로 세지 않는다
      # 따로 띄워야 set -e가 살아 있어서, 조회가 실패하면 요청까지 가지 않는다.
      /bin/bash "$SELF" request >/dev/null || rc=$?
      case $rc in
        0) notify "VM을 받았습니다. Claude에게 이어서 해 달라고 하세요." ;;
        75) rm -f "$STATE/failures"; return 0 ;;
        *)
          # 와이파이가 잠깐 끊긴 것과 정말 고칠 것을 가르려고, 다섯 번 이어서 실패해야 멈춘다.
          echo x >>"$STATE/failures"
          [ "$(wc -l <"$STATE/failures")" -ge 5 ] || return 0
          log "다섯 번 이어서 실패해 반복 요청을 멈춥니다."
          notify "VM 요청이 멈췄습니다. Claude에게 확인해 달라고 하세요."
          ;;
      esac
      loop stop
      ;;
    stop)
      rm -f "$STATE/failures"
      if [ "$(uname)" = Darwin ]; then
        rm -f "$plist"
        echo "반복 요청을 껐습니다."
        launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true # 스스로를 끄는 경우라 맨 끝에 둔다
      else
        (crontab -l 2>/dev/null | grep -vF "$SELF" || true) | crontab -
        echo "반복 요청을 껐습니다."
      fi
      ;;
    status)
      if [ "$(uname)" = Darwin ]; then
        launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1 && echo "켜져 있음" || echo "꺼져 있음"
      else
        case "$(crontab -l 2>/dev/null)" in *"$SELF"*) echo "켜져 있음" ;; *) echo "꺼져 있음" ;; esac
      fi
      if [ -f "$STATE/request.log" ]; then
        echo "자리 없음 $(grep -c '자리 없음' "$STATE/request.log" || true)번. 마지막 기록:"
        tail -3 "$STATE/request.log"
      fi
      ;;
    *) die "loop start | status | stop" ;;
  esac
}

connect() {
  local name=${1:-$NAME} id ip=""
  [ "$name" = micro ] && name=dev-vm-micro
  if grep -qiE "^[[:space:]]*Host[[:space:]](.*[[:space:]])?$name([[:space:]]|\$)" "$HOME/.ssh/config" 2>/dev/null; then
    die "ssh 설정(.ssh/config)에 이미 다른 $name 이 있습니다. 그 이름을 바꾼 뒤 다시 돌려 주세요."
  fi
  id=$(instance_id "$name")
  [ -n "$id" ] || die "$name VM이 아직 없습니다."
  for _ in $(seq 30); do
    ip=$(oci compute instance list-vnics --instance-id "$id" | jq -r '.data[0]."public-ip" // empty')
    [ -n "$ip" ] && break
    sleep 10
  done
  [ -n "$ip" ] || die "VM이 5분 안에 켜지지 않았습니다. 오라클 콘솔에서 상태를 봐 주세요."
  # Host가 아니라 Match로 적는다. Orca는 Host만 읽어 SSH 호스트로 등록하는데, 그쪽으로 연결하면
  # VM에 Orca 서버가 하나 더 떠서 서로 엉킨다.
  cat >"$HOME/.ssh/$name.config" <<SSH
Match originalhost $name
  HostName $ip
  User ubuntu
  IdentityFile ~/.ssh/$NAME
  IdentitiesOnly yes
  ServerAliveInterval 30
SSH
  touch "$HOME/.ssh/config"
  chmod 600 "$HOME/.ssh/config" "$HOME/.ssh/$name.config"
  if ! grep -qxF "Include ~/.ssh/$name.config" "$HOME/.ssh/config"; then
    cp "$HOME/.ssh/config" "$HOME/.ssh/config.before-$name"
    printf 'Include ~/.ssh/%s.config\n\n%s\n' "$name" "$(cat "$HOME/.ssh/config")" >"$HOME/.ssh/config.new"
    cat "$HOME/.ssh/config.new" >"$HOME/.ssh/config" # 심볼릭 링크일 수 있어 덮어쓰기만 한다
    rm "$HOME/.ssh/config.new"
  fi
  for _ in $(seq 18); do
    if ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new "$name" true 2>/dev/null; then
      echo "접속됩니다: ssh $name"
      return
    fi
    sleep 10
  done
  die "VM은 있는데 ssh 접속이 안 됩니다. ssh -v $name 으로 원인을 봐 주세요."
}

case "${1:-}" in
  guard) case "${2:-}" in *@*.*) guard "$2" "${3:-}" ;; *) die "비용 알림을 받을 메일 주소를 적어 주세요: oracle.sh guard <메일>" ;; esac ;;
  request) request "${2:-}" ;;
  loop) loop "${2:-}" ;;
  connect) connect "${2:-}" ;;
  *) sed -n '2,11p' "$0"; exit 1 ;;
esac
