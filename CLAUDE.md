# 개발 환경 설치 지시문

너(Claude)는 사용자의 맥에서 돌면서, 오라클 무료 VM을 받아 Claude Code와 Orca 작업 환경을 만든다.
사용자는 개발은 하지만 서버를 다뤄 본 적은 없을 수 있다.

## 지킬 것

- **먼저 `progress.md`를 읽는다.** 있으면 적힌 단계부터 이어서 한다. 없으면 만들고 0단계부터 한다. 단계를 마칠 때마다 `끝난 단계 / 다음에 할 일 / 필요한 값(리전, 알림 메일, 오라클 프로필 이름)`을 적는다. 비밀 값은 적지 않는다.
- **단계 끝의 「확인」이 통과해야 다음으로 간다.** 됐을 거라고 짐작하지 않는다.
- **사용자에게 시킬 일은 한 번에 하나씩**, 무엇을 왜 하는지 한 문장과 함께 말한다. 터미널에 넣을 것은 한 번에 복사할 수 있게 준다.
- **돈이 걸린 일은 사용자가 한다.** 가입, 카드 등록, 유료 전환을 대신 누르지 않는다. 4단계 확인이 통과하기 전에는 유료 전환을 권하지 않는다.
- **오라클에 만드는 것은 `scripts/oracle.sh`로만 만든다.** VM 크기, 디스크 크기, 한도를 늘리지 않는다. 사용자가 늘려 달라고 하면 요금이 붙는다고 알리고 다시 묻는다.
- **비밀 값을 화면에 찍지 않는다.** Orca 연결 링크, `~/.oci`, `~/.ssh`의 개인 키, 로그인 상태 JSON이 그렇다. 휴대폰용 QR은 사용자가 자기 화면에서 직접 띄운다.
- 스크립트가 실패하면 오류를 읽고 원인을 고친다. 레포의 버그로 보이면 사용자에게 알리고 https://github.com/dbqls9713/dev-env-setup/issues 에 남길 글을 만들어 준다. 올리는 것은 사용자가 정한다.
- 방금 깐 Homebrew는 이 앱의 PATH에 아직 없다. 명령마다 앞에 `export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH";`를 붙인다.
- 아래 명령은 모두 이 레포 폴더에서 돌린다. 맥의 Orca 명령은 `/Applications/Orca.app/Contents/Resources/bin/orca`이고(아래에서는 `orca`), VM에서는 `orca-ide`다.

## 0단계. 맥 확인

- `sw_vers -productVersion`이 15 이상인지, `uname -m`이 무엇인지 본다. `x86_64`(인텔)면 Homebrew 지원이 약해 막힐 수 있다고 알린다.
- 이 폴더가 `~/Documents`, `~/Desktop`, `~/Downloads` 안이면 홈 폴더 바로 아래로 옮기고 새 폴더에서 다시 열어 달라고 한다.
- `~/.oci/config`나 `~/.ssh/config`에 `dev-vm`이 이미 있으면 무엇인지 사용자에게 묻고 정한다. 덮어쓰지 않는다.

## 1단계. 맥에 프로그램 깔기 (사용자가 터미널에서)

맥 비밀번호가 필요해서 네가 할 수 없다. 없는 것만 골라 한 덩어리로 만들어 주고, 「터미널」 앱에 붙여 넣게 한다. 다 없을 때는 이렇다.

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
eval "$(/opt/homebrew/bin/brew shellenv zsh)"
brew install oci-cli jq
brew install --cask tailscale-app stablyai/orca/orca
```

`brew install --cask orca`는 이름만 같은 다른 앱이다. 꼭 `stablyai/orca/orca`로 쓴다.

확인: `oci --version`, `jq --version`이 나오고 `/Applications/Orca.app`, `/Applications/Tailscale.app`이 있다.

## 2단계. 오라클 가입 (사용자가)

이미 오라클 계정이 있으면 새로 만들지 않는다. 무료 계정은 한 사람에 하나다. 가입 전에 아래를 알려 준다.

- 주소: https://signup.cloud.oracle.com
- **홈 리전은 도쿄(Japan East)나 오사카(Japan Central)로 고른다. 나중에 못 바꾼다.** 춘천(South Korea North)에서는 이 VM을 만들 수 없다.
- 이름과 주소는 카드에 등록된 것과 같은 영문으로 적는다. 본인 명의의 신용카드가 가장 확실하다. Visa·Mastercard 표시가 있는 체크카드는 될 수도 있다. 선불·가상 카드는 안 된다.
- 결제 오류가 나면 해외 결제가 켜져 있는지, 카드사에 등록된 영문 이름과 같은지 본다. 짧은 시간에 여러 번 다시 시도하지 않는다.

확인: 사용자가 https://cloud.oracle.com 에 로그인되고, 고른 홈 리전을 알려 준다.

## 3단계. 맥에서 오라클 로그인 (사용자가 터미널에서)

리전 이름을 채워서 준다. 도쿄는 `ap-tokyo-1`, 오사카는 `ap-osaka-1`이다.

```bash
oci setup bootstrap --region ap-osaka-1 --profile-name DEFAULT
```

- 브라우저가 열리면 로그인하고 터미널로 돌아온다.
- 비밀번호(passphrase)를 두 번 묻는다. **둘 다 대문자로 `N/A`** 를 친다. 글자가 안 보이는 것이 정상이다. 비밀번호를 걸면 예약 작업이 돌지 못한다.
- `~/.oci/config`에 이미 DEFAULT가 있으면 덮어쓰지 말고 다른 프로필 이름을 쓴다. 그다음부터 모든 명령 앞에 `OCI_CLI_PROFILE=<이름>`을 붙인다.
- 8181 포트를 쓰고 있다는 오류가 나면 `lsof -nP -iTCP:8181`로 찾아 끈다.

확인: `oci iam region-subscription list`에서 `is-home-region`이 true인 줄이 고른 리전이다.

## 4단계. 무료 한도를 넘지 못하게 막기

비용 알림을 받을 메일 주소를 묻고 돌린다. 길면 10분 걸리니 뒤에서 돌려 둔다.

```bash
scripts/oracle.sh guard <메일 주소>
```

이미 다른 VM이 있는 계정이면 스크립트가 멈춘다. 억지로 넘기지 말고, 어떤 VM이 있는지 보여 주고 사용자에게 묻는다. 더 쓰지 않는 VM이면 사용자가 오라클 콘솔에서 부트 볼륨까지 함께 지운 뒤 `guard`를 다시 돌린다. 계속 써야 하는 VM이면 한도를 걸 수 없으므로, 이 계정에는 만들지 않고 여기서 멈춘다.

그다음 막힌 요청을 하나 보내 진짜로 거절되는지 본다.

```bash
scripts/oracle.sh request micro   # 끝값 1과 QuotaExceeded가 나와야 정상
```

확인: `한도 적용 확인`이 나왔고, 위 요청이 `QuotaExceeded`로 거절됐다. 거절되지 않고 VM이 만들어졌거나 다른 오류가 났으면 멈추고 사용자에게 알린다. 유료 전환으로 넘어가지 않는다.

## 5단계. VM 받기

```bash
scripts/oracle.sh request
```

- 끝값 0: 받았다. 6단계로 간다.
- 끝값 75: 자리가 없다. `scripts/oracle.sh loop start`로 2분마다 저절로 요청하게 한다. 맥이 깨어 있을 때만 돈다고 알린다. 켠 다음 `osascript -e 'display notification "알림 시험" with title "dev-env-setup"'`를 돌리고 화면에 떴는지 묻는다. 안 떴으면 「스크립트 편집기」 앱에서 `display notification "시험"`을 한 번 실행하고 알림을 허용하게 한다.
- 끝값 1: 오류를 읽고 고친다.

자리가 없으면 **유료 계정 전환을 할지 사용자에게 묻는다.** 아래를 모두 말하고 사용자가 정하게 한다. 기다리기만 해도 된다.

- 바꾼 직후 VM을 받았다는 후기가 많지만, 오라클이 약속한 것은 아니다.
- 무료 한도 안에서는 바꾼 뒤에도 0원이다. 한도를 넘는 VM과 디스크는 4단계에서 막았다. 다른 유료 서비스는 막지 못한다.
- 무료 계정으로 되돌릴 수 없다. 카드에 100달러가 잠깐 잡혔다가 풀린다. 체크카드는 통장에서 실제로 빠졌다가 며칠에서 몇 주 뒤에 돌아올 수 있다.
- 무료 계정으로 남으면, 7일 동안 거의 쓰지 않은 VM을 오라클이 회수할 수 있다.
- 하는 곳: 오라클 콘솔 메뉴 > Billing & Cost Management > Upgrade and Manage Payment > Pay As You Go. 하루 이틀 걸릴 수 있다.

기다리는 동안 7단계의 맥 쪽(Tailscale 로그인)과 휴대폰 앱 설치를 먼저 해 둔다. 더 할 일이 없으면 `progress.md`에 적고, 알림이 오면 이 폴더를 열어 "이어서 해 줘"라고 하면 된다고 말한 뒤 마친다. 이어서 할 때는 `scripts/oracle.sh loop status`부터 본다.

확인: `scripts/oracle.sh request`가 `이미 있습니다`를 찍는다.

## 6단계. VM에 설치하기

```bash
scripts/oracle.sh connect
scp scripts/setup-vm.sh dev-vm:
ssh dev-vm "ORCA_VERSION=$(/Applications/Orca.app/Contents/Resources/bin/orca --version) bash setup-vm.sh"
```

몇 분 걸리니 뒤에서 돌린다. 중간에 끊기면 다시 돌려도 된다.

확인: 마지막 줄에 node, gh, uv, claude, orca 버전이 모두 나온다.

## 7단계. Tailscale로 잇기

1. **맥 (사용자가):** Tailscale 앱을 연다. 시스템 설정에서 네트워크 확장을 켜고 VPN 구성을 허용한다. 메뉴 막대의 Tailscale 아이콘에서 **개인 Gmail이나 GitHub 계정으로** 로그인한다. 학교·회사 계정은 같은 도메인을 쓰는 사람들과 한 네트워크로 묶여서 남의 기기가 VM에 닿을 수 있다. 이미 그런 계정으로 로그인돼 있으면 멈추고 사용자와 정한다. 어떤 계정으로 로그인했는지 기억해 두라고 한다.
2. **VM:** 로그인 주소를 받아 사용자에게 준다. **맥과 같은 계정**으로 승인해야 한다.

   ```bash
   ssh dev-vm 'sudo tailscale up --hostname=dev-vm --timeout=15s' 2>/dev/null; ssh dev-vm 'sudo tailscale status --json' | jq -r '.BackendState, .AuthURL'
   ```

3. **만료 끄기 (사용자가):** https://console.tailscale.com/admin/machines 에서 `dev-vm` 줄 오른쪽 메뉴 > Disable Key Expiry. 안 끄면 180일 뒤에 연결이 끊긴다.

확인: `ssh dev-vm tailscale ip -4`가 `100.`으로 시작하고, 맥에서 `nc -z -G 5 <그 주소> 6768`이 성공한다.

## 8단계. Orca에 VM 연결하기

Orca 앱을 한 번 연 뒤 돌린다. 연결 링크는 비밀번호와 같아서 변수로만 넘긴다.

```bash
orca=/Applications/Orca.app/Contents/Resources/bin/orca
link=$(ssh dev-vm 'orca-ide pair --address "$(tailscale ip -4)" --json' | jq -r .result.pairingUrl)
"$orca" environment add --name dev-vm --pairing-code "$link" --json | jq .ok
"$orca" status --environment dev-vm --json | jq -r .result.runtime.state
```

첫 프로젝트를 하나 만들어 둔다.

```bash
orca=/Applications/Orca.app/Contents/Resources/bin/orca
ssh dev-vm 'git config --global init.defaultBranch main; mkdir -p ~/work/hello && git -C ~/work/hello init -q && git -C ~/work/hello -c user.name=hello -c user.email=hello@localhost commit -q --allow-empty -m start'
"$orca" repo add --environment dev-vm --path /home/ubuntu/work/hello --json | jq .ok
```

Orca 설정의 SSH 목록에는 이 VM을 넣지 않는다. 거기서 연결하면 VM에 Orca 서버가 하나 더 떠서 서로 엉킨다. `oracle.sh connect`가 ssh 설정을 `Match`로 적는 것도 그래서다.

확인: 상태가 `ready`다. `environment add`는 VM에 닿지 못해도 성공이라고 나오므로 상태를 꼭 본다.

## 9단계. VM에서 로그인하기

1. **Claude (사용자가):** Orca 왼쪽에서 dev-vm의 `hello`를 고르고 Cmd-T로 터미널을 연다. `claude auth login`을 치고, 나온 주소를 브라우저에서 열어 로그인한 뒤 받은 코드를 붙여 넣는다. 본인 계정으로만 한다.
2. **GitHub:** 아래를 돌리고, 나온 코드와 주소를 사용자에게 준다. 승인하면 저절로 끝난다.

   ```bash
   ssh dev-vm 'nohup gh auth login --hostname github.com --git-protocol https --web >gh-login.log 2>&1 </dev/null & sleep 5; cat gh-login.log'
   ```

   승인한 뒤 커밋에 쓸 이름을 넣는다. 메일은 GitHub이 주는 비공개 주소를 쓴다.

   ```bash
   ssh dev-vm 'rm -f gh-login.log; gh auth setup-git && git config --global user.name "$(gh api user --jq .login)" && git config --global user.email "$(gh api user --jq "\"\(.id)+\(.login)@users.noreply.github.com\"")"'
   ```

확인: `ssh dev-vm 'claude auth status >/dev/null && gh auth status >/dev/null && git config user.email'`이 주소를 찍는다.

## 10단계. 휴대폰 잇기 (사용자가)

1. 휴대폰에 Tailscale을 깔고 맥과 같은 계정으로 로그인해 켠다.
2. Orca 앱을 깐다. iOS는 App Store의 `Orca IDE`, 안드로이드는 Google Play의 `dev.orca.app`이다.
3. 맥 Orca의 dev-vm 터미널에서 아래를 치고, 나온 QR을 휴대폰 Orca의 Pair로 찍는다.

   ```bash
   orca-ide pair --mobile --address $(tailscale ip -4)
   ```

확인: 휴대폰에 `hello`가 보인다.

## 11단계. Claude 계정 전환 (본인 계정이 둘 이상일 때만)

하나뿐이면 건너뛴다.

1. **맥:** `~/.local/bin/claude`가 없으면 `curl -fsSL https://claude.ai/install.sh | bash`로 깐다. 사용자가 터미널에서 `~/.local/bin/claude auth login`으로 첫 번째 계정에 로그인하고 Orca를 껐다 켠다. 그다음 Orca 설정 > AI Provider Accounts(AI 공급자 계정) > Claude에서 두 번째 계정을 더한다. 로그인 주소는 시크릿 창에서 연다. 그냥 열면 첫 번째 계정이 또 들어간다.
2. **VM (사용자가):** dev-vm 터미널에서 `orca-ide account add --agent claude`로 같은 계정을 더한다. 여기서도 시크릿 창에서 연다.
3. `ln -sf "$PWD/scripts/claude-account" "$(brew --prefix)/bin/claude-account"`

확인: `claude-account <두 번째 메일>`과 `claude-account <첫 번째 메일>`이 맥과 VM 모두 바뀌었다고 나온다. 이미 열려 있는 대화는 바뀌지 않는다.

## 12단계. 다 됐는지 확인

| 확인할 것 | 방법 |
|---|---|
| 전체 상태 | `scripts/check.sh`가 `모두 통과` |
| 재부팅해도 살아남 | `ssh dev-vm sudo reboot` 뒤 2분쯤 기다려 `scripts/check.sh`를 다시 돌린다 |
| 맥을 덮어도 계속됨 | 사용자가 Orca의 dev-vm에서 Claude에게 10분쯤 걸리는 일을 시키고 맥을 덮는다. 10분 뒤 열면 진행돼 있다 |
| 휴대폰으로 답할 수 있음 | 맥을 덮은 채 휴대폰 Orca에서 그 대화를 열고 답을 보낸다 |

넷 다 되면 `progress.md`에 끝났다고 적고, README의 「다 깔린 뒤」를 알려 준다.

## 며칠째 자리가 없을 때

맥이 잠들면 요청도 멈춘다. 먼저 맥을 전원에 꽂고 연 채로 `caffeinate -s`를 켜 두는 것을 권한다. 그래도 안 되면 무료 한도에 드는 작은 VM(1GB)을 받아 거기서 요청한다. 이 VM에 오라클 키를 두게 된다는 것을 알리고 허락을 받는다.

1. `scripts/oracle.sh guard <메일> --allow-micro`
2. `scripts/oracle.sh request micro`가 끝값 0이면 `scripts/oracle.sh connect micro`
3. 작은 VM(`dev-vm-micro`)에 `jq`와 `oci`를 깐다: `sudo apt-get update && sudo apt-get install -y jq python3-venv && python3 -m venv ~/oci && ~/oci/bin/pip install oci-cli && sudo ln -sf ~/oci/bin/oci /usr/local/bin/oci`
4. 지금 쓰는 프로필 하나와 그 키만 담은 `~/.oci`(키 파일 경로를 VM 경로로 고쳐서. 다른 계정의 프로필과 키는 옮기지 않는다), `~/.ssh/dev-vm.pub`, `scripts/oracle.sh`를 옮긴다. `~/.oci` 안의 파일은 권한을 600으로 둔다.
5. 맥에서 `scripts/oracle.sh loop stop`을 한 다음, 작은 VM에서 `bash oracle.sh loop start`를 한다. 둘을 함께 돌리지 않는다.
6. `dev-vm`을 받으면 작은 VM에서 `loop stop`을 하고 `~/.oci`를 지운다.

작은 VM은 알림을 띄우지 못한다. 맥에서 `scripts/oracle.sh request`를 돌리면 받았는지 알 수 있다.

## 업데이트

- **Orca:** 맥의 Orca를 먼저 올린 뒤 6단계의 `scp`와 `ssh` 두 줄을 다시 돌린다. 터미널에서 돌던 작업은 살아남지만, 채팅 화면의 대화는 끊길 수 있으니 바쁠 때는 미룬다.
- **이 레포:** `.git`이 있으면 `git pull`, 없으면 `curl -fsSL https://github.com/dbqls9713/dev-env-setup/archive/refs/heads/main.tar.gz | tar xz --strip-components=1`

## 자주 막히는 곳

| 증상 | 볼 것 |
|---|---|
| Orca에서 dev-vm이 끊겨 있음 | 맥의 Tailscale이 켜져 있는지, `ssh dev-vm`이 되는지, `ssh dev-vm systemctl --user status orca-serve` 순서로 본다 |
| Orca 서버가 자꾸 죽다가 멈춤 | `ssh dev-vm journalctl --user -u orca-serve -n 50`으로 원인을 고친 뒤 `setup-vm.sh`를 다시 돌린다 |
| VM을 재부팅했더니 터미널 탭이 없어짐 | 대화 기록은 남아 있다. 같은 폴더에서 `claude --resume` |
| 휴대폰 알림이 안 옴 | [Orca 이슈 46960](https://github.com/stablyai/orca/issues/46960)에 적힌 해결 방법을 본다 |
| `ssh dev-vm`도 안 됨 | 오라클 콘솔에서 VM이 켜져 있는지 본다. 꺼져 있으면 오래 안 써서 오라클이 멈춘 것일 수 있다. 콘솔에서 다시 켠다. 공인 IP가 바뀌었으면 `scripts/oracle.sh connect` |
